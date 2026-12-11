import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
public final class ClipboardMonitor {
    public var onText: ((String) -> Void)?
    public var onImage: ((Data) -> Void)?

    private let pasteboard: NSPasteboard
    private let interval: TimeInterval
    private let maxImageBytes = 8 * 1024 * 1024
    private var timer: Timer?
    private var lastChangeCount: Int

    public init(pasteboard: NSPasteboard = .general, interval: TimeInterval = 0.35) {
        self.pasteboard = pasteboard
        self.interval = interval
        self.lastChangeCount = pasteboard.changeCount
    }

    public func start() {
        guard timer == nil else { return }
        lastChangeCount = pasteboard.changeCount
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.poll()
            }
        }
        timer.tolerance = interval / 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func markHandled() {
        lastChangeCount = pasteboard.changeCount
    }

    private func poll() {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount

        let types = pasteboard.types ?? []
        if types.contains(where: { $0.rawValue == "org.nspasteboard.ConcealedType" }) ||
            types.contains(where: { $0.rawValue == "com.agilebits.onepassword" }) {
            return
        }

        if types.contains(.fileURL) {
            // 访达里复制图片文件时把文件内容当作图片收下；普通文件仍按路径忽略。
            if let data = imageFileData() {
                onImage?(data)
            }
            return
        }

        if let data = imageData() {
            onImage?(data)
            return
        }
        if let text = pasteboard.string(forType: .string), !text.isEmpty {
            onText?(text)
        }
    }

    private func imageData() -> Data? {
        let png = pasteboard.data(forType: .png).flatMap { $0.count <= maxImageBytes ? $0 : nil }
        if let png, let image = NSImage(data: png) {
            // 有些应用只放一张纯色占位 PNG，真实像素在 TIFF 里。
            if uniformColor(of: image) != nil,
               let alt = tiffPNG(),
               let altImage = NSImage(data: alt),
               uniformColor(of: altImage) == nil {
                return alt
            }
            return png
        }
        if let png = tiffPNG() {
            return png
        }
        guard let image = NSImage(pasteboard: pasteboard) else { return nil }
        return decodedPNG(from: image)
    }

    private func tiffPNG() -> Data? {
        guard let tiff = pasteboard.data(forType: .tiff),
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]),
              png.count <= maxImageBytes else {
            return nil
        }
        return png
    }

    private func uniformColor(of image: NSImage) -> NSColor? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        let stepX = max(1, rep.pixelsWide / 16)
        let stepY = max(1, rep.pixelsHigh / 16)
        var first: NSColor?
        for y in stride(from: 0, to: rep.pixelsHigh, by: stepY) {
            for x in stride(from: 0, to: rep.pixelsWide, by: stepX) {
                guard let color = rep.colorAt(x: x, y: y) else { continue }
                guard let base = first else {
                    first = color
                    continue
                }
                if abs(color.redComponent - base.redComponent) > 0.02 ||
                    abs(color.greenComponent - base.greenComponent) > 0.02 ||
                    abs(color.blueComponent - base.blueComponent) > 0.02 ||
                    abs(color.alphaComponent - base.alphaComponent) > 0.02 {
                    return nil
                }
            }
        }
        return first
    }

    private func imageFileData() -> Data? {
        guard let url = pasteboard.readObjects(forClasses: [NSURL.self], options: nil)?.first as? URL,
              let type = (try? url.resourceValues(forKeys: [.typeIdentifierKey]))?.typeIdentifier,
              UTType(type)?.conforms(to: .image) == true else {
            return nil
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        return decodedPNG(from: image)
    }

    private func decodedPNG(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]),
              png.count <= maxImageBytes else {
            return nil
        }
        return png
    }
}
