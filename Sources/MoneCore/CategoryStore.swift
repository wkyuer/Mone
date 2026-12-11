import Foundation

@MainActor
public final class CategoryStore: ObservableObject {
    public static let palette = ["#2F80ED", "#F2994A", "#EB5757", "#27AE60", "#9B51E0", "#2D9CDB"]

    public struct ColorOption: Identifiable, Sendable {
        public let name: String
        public let hex: String
        public var id: String { hex }
    }

    public static let colorOptions: [ColorOption] = [
        ColorOption(name: "蓝色", hex: "#2F80ED"),
        ColorOption(name: "橙色", hex: "#F2994A"),
        ColorOption(name: "红色", hex: "#EB5757"),
        ColorOption(name: "绿色", hex: "#27AE60"),
        ColorOption(name: "紫色", hex: "#9B51E0"),
        ColorOption(name: "青色", hex: "#2D9CDB"),
        ColorOption(name: "黄色", hex: "#F2C94C"),
        ColorOption(name: "粉色", hex: "#EB5AA3"),
        ColorOption(name: "灰色", hex: "#828282")
    ]

    @Published public private(set) var categories: [ClipCategory] = []

    private let file: URL

    public init(directory: URL) {
        self.file = directory.appendingPathComponent("categories.json")
        load()
    }

    @discardableResult
    public func add(name: String) -> ClipCategory? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let color = Self.palette[categories.count % Self.palette.count]
        let category = ClipCategory(name: trimmed, colorHex: color)
        categories.append(category)
        save()
        return category
    }

    public func setColor(hex: String, for category: ClipCategory) {
        guard let index = categories.firstIndex(where: { $0.id == category.id }) else { return }
        categories[index].colorHex = hex
        save()
    }

    public func delete(_ category: ClipCategory) {
        categories.removeAll { $0.id == category.id }
        save()
    }

    // 拖动排序：把 id 移到 targetID 的位置，from < to 时落在目标之后，否则落在目标之前。
    public func move(_ id: UUID, to targetID: UUID) {
        guard id != targetID,
              let from = categories.firstIndex(where: { $0.id == id }),
              let to = categories.firstIndex(where: { $0.id == targetID }) else { return }
        let item = categories.remove(at: from)
        categories.insert(item, at: to)
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: file),
              let decoded = try? JSONDecoder().decode([ClipCategory].self, from: data) else {
            return
        }
        categories = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(categories) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
