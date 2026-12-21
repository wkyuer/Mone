import AppKit
import Combine
import Foundation

@MainActor
public final class HistoryStore: ObservableObject {
    @Published public private(set) var items: [ClipItem] = []

    public let directory: URL
    private let imagesDirectory: URL
    private let historyFile: URL
    private let maxItems = 400
    private let maxImageBytes = 8 * 1024 * 1024

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public init(directory: URL? = nil) {
        let support = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let base = directory ?? support.appendingPathComponent("Mone", isDirectory: true)
        if directory == nil {
            let legacy = support.appendingPathComponent("QClip", isDirectory: true)
            if !FileManager.default.fileExists(atPath: base.path),
               FileManager.default.fileExists(atPath: legacy.path) {
                try? FileManager.default.moveItem(at: legacy, to: base)
            }
        }
        self.directory = base
        self.imagesDirectory = base.appendingPathComponent("images", isDirectory: true)
        self.historyFile = base.appendingPathComponent("history.json")
        try? FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        load()
    }

    // MARK: - Capture

    @discardableResult
    public func addText(_ text: String, sourceDevice: String? = nil) -> ClipItem? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let item = ClipItem(kind: .text, text: text, sourceDevice: sourceDevice, hash: ClipHash.text(text))
        return insert(item)
    }

    @discardableResult
    public func addImage(_ data: Data, sourceDevice: String? = nil) -> ClipItem? {
        guard !data.isEmpty, data.count <= maxImageBytes else { return nil }
        let hash = ClipHash.image(data)
        let fileName = "\(hash).png"
        let fileURL = imagesDirectory.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? data.write(to: fileURL, options: .atomic)
        }
        let item = ClipItem(kind: .image, imageFile: fileName, sourceDevice: sourceDevice, hash: hash)
        return insert(item)
    }

    @discardableResult
    public func receive(_ wire: WireClip) -> ClipItem? {
        let source = wire.sourceDevice.isEmpty ? nil : wire.sourceDevice
        switch wire.kind {
        case .text:
            guard let text = wire.text else { return nil }
            return addText(text, sourceDevice: source)
        case .image:
            guard let encoded = wire.imageBase64, let data = Data(base64Encoded: encoded) else { return nil }
            return addImage(data, sourceDevice: source)
        }
    }

    // MARK: - Mutations

    @discardableResult
    private func insert(_ item: ClipItem) -> ClipItem? {
        if let index = items.firstIndex(where: { $0.hash == item.hash }) {
            var existing = items.remove(at: index)
            existing.createdAt = item.createdAt
            if let source = item.sourceDevice {
                existing.sourceDevice = source
            }
            items.insert(existing, at: 0)
            save()
            return existing
        }

        items.insert(item, at: 0)
        trim()
        save()
        return item
    }

    public func togglePin(_ item: ClipItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isPinned.toggle()
        save()
    }

    public func assign(categoryID: UUID?, to item: ClipItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].categoryID = categoryID
        save()
    }

    public func rename(_ item: ClipItem, to name: String) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        items[index].customName = trimmed.isEmpty ? nil : trimmed
        save()
    }

    public func clearCategory(_ categoryID: UUID) {
        var changed = false
        for index in items.indices where items[index].categoryID == categoryID {
            items[index].categoryID = nil
            changed = true
        }
        if changed {
            save()
        }
    }

    public func touch(_ item: ClipItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].useCount = items[index].usage + 1
        save()
    }

    public func delete(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
        cleanupImages()
        save()
    }

    public func clearUnpinned() {
        // 常用与已归入标签的内容保留，只清临时历史。
        items.removeAll { !$0.isPinned && $0.categoryID == nil }
        cleanupImages()
        save()
    }

    public func clearPinned() {
        items.removeAll { $0.isPinned }
        cleanupImages()
        save()
    }

    public func clearItems(in categoryID: UUID) {
        items.removeAll { $0.categoryID == categoryID }
        cleanupImages()
        save()
    }

    public func clearAll() {
        items.removeAll()
        cleanupImages()
        save()
    }

    public func applyRetention(maxAge: TimeInterval?, now: Date = Date()) {
        guard let maxAge else { return }
        let cutoff = now.addingTimeInterval(-maxAge)
        let before = items.count
        items.removeAll { !$0.isPinned && $0.createdAt < cutoff }
        guard items.count != before else { return }
        cleanupImages()
        save()
    }

    // MARK: - Pasteboard

    @discardableResult
    public func copyToPasteboard(_ item: ClipItem) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        switch item.kind {
        case .text:
            return pasteboard.setString(item.text ?? "", forType: .string)
        case .image:
            guard let data = imageData(for: item), let image = NSImage(data: data) else { return false }
            // 同时写入 PNG 与 TIFF，兼容只认 TIFF 的粘贴目标。
            if let tiff = image.tiffRepresentation {
                pasteboard.setData(tiff, forType: .tiff)
            }
            return pasteboard.setData(data, forType: .png)
        }
    }

    public func imageData(for item: ClipItem) -> Data? {
        guard let fileName = item.imageFile else { return nil }
        return try? Data(contentsOf: imagesDirectory.appendingPathComponent(fileName))
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: historyFile),
              let decoded = try? decoder.decode([ClipItem].self, from: data) else {
            return
        }
        items = decoded
    }

    private func save() {
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: historyFile, options: .atomic)
    }

    private func trim() {
        guard items.count > maxItems else { return }
        var index = items.count - 1
        while index >= 0 && items.count > maxItems {
            if !items[index].isPinned {
                items.remove(at: index)
            }
            index -= 1
        }
    }

    private func cleanupImages() {
        let referenced = Set(items.compactMap(\.imageFile))
        guard let files = try? FileManager.default.contentsOfDirectory(at: imagesDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files where !referenced.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
