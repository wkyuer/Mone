import Foundation
import CryptoKit

public enum ClipKind: String, Codable, Sendable {
    case text
    case image
}

public struct ClipItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var kind: ClipKind
    public var text: String?
    public var imageFile: String?
    public var createdAt: Date
    public var isPinned: Bool
    public var sourceDevice: String?
    public var hash: String
    public var categoryID: UUID?
    public var useCount: Int?

    public init(
        id: UUID = UUID(),
        kind: ClipKind,
        text: String? = nil,
        imageFile: String? = nil,
        createdAt: Date = Date(),
        isPinned: Bool = false,
        sourceDevice: String? = nil,
        hash: String,
        categoryID: UUID? = nil,
        useCount: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.imageFile = imageFile
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.sourceDevice = sourceDevice
        self.hash = hash
        self.categoryID = categoryID
        self.useCount = useCount
    }

    public var searchableText: String {
        switch kind {
        case .text:
            return text ?? ""
        case .image:
            return "图片 image"
        }
    }

    public var usage: Int {
        useCount ?? 0
    }

    public var characterCount: Int {
        text?.count ?? 0
    }
}

public struct ClipCategory: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var colorHex: String
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, colorHex: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.createdAt = createdAt
    }
}

public struct WireClip: Codable, Sendable {
    public var kind: ClipKind
    public var text: String?
    public var imageBase64: String?
    public var createdAt: Date
    public var sourceDevice: String
    public var hash: String

    public init(kind: ClipKind, text: String? = nil, imageBase64: String? = nil, createdAt: Date = Date(), sourceDevice: String, hash: String) {
        self.kind = kind
        self.text = text
        self.imageBase64 = imageBase64
        self.createdAt = createdAt
        self.sourceDevice = sourceDevice
        self.hash = hash
    }
}

public struct SyncSettings: Equatable, Sendable {
    public var enabled: Bool
    public var code: String
    public var deviceName: String

    public init(enabled: Bool = false, code: String = "", deviceName: String = "") {
        self.enabled = enabled
        self.code = code
        self.deviceName = deviceName
    }

    public var normalizedCode: String {
        code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    public var effectiveDeviceName: String {
        let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Mac" : trimmed
    }
}

public enum ClipHash {
    public static func text(_ string: String) -> String {
        digest(Data(("t:" + string).utf8))
    }

    public static func image(_ data: Data) -> String {
        digest(Data("i:".utf8) + data)
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
