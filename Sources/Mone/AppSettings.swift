import Foundation
import MoneCore
import ServiceManagement

final class AppSettings: ObservableObject {
    static let retentionTitles = ["天", "周", "个月", "年", "永久"]
    static let retentionDays: [Int?] = [1, 7, 30, 365, nil]

    @Published var enabled: Bool
    @Published var code: String
    @Published var deviceName: String
    @Published var hotKeyKeyCode: UInt32
    @Published var hotKeyModifiers: UInt32
    @Published var retentionIndex: Int
    @Published var hideMenuBarIcon: Bool
    @Published var launchAtLogin: Bool
    @Published var finderMenuEnabled: Bool
    @Published var finderNewFileEnabled: Bool
    @Published var finderTerminalEnabled: Bool

    // 设置窗口的临时状态（不持久化）。
    @Published var isRecordingHotKey = false
    @Published var confirmingDeleteHistory = false
    var hotKeyMonitor: Any?

    let deviceID: String
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let storedID = defaults.string(forKey: "qclip.deviceID"), !storedID.isEmpty {
            deviceID = storedID
        } else {
            let newID = UUID().uuidString
            deviceID = newID
            defaults.set(newID, forKey: "qclip.deviceID")
        }

        enabled = defaults.bool(forKey: "qclip.syncEnabled")

        if let storedCode = defaults.string(forKey: "qclip.syncCode"), !storedCode.isEmpty {
            code = storedCode
        } else {
            let newCode = Self.randomCode()
            code = newCode
            defaults.set(newCode, forKey: "qclip.syncCode")
        }

        deviceName = defaults.string(forKey: "qclip.deviceName")
            ?? Host.current().localizedName
            ?? "Mac"

        // 默认 ⌘⇧V（kVK_ANSI_V = 9）。
        hotKeyKeyCode = UInt32(defaults.object(forKey: "mone.hotKey.keyCode") as? Int ?? 9)
        hotKeyModifiers = UInt32(defaults.object(forKey: "mone.hotKey.modifiers") as? Int ?? (256 | 512))
        // 默认永久保留，避免升级后误删历史。
        retentionIndex = min(max(defaults.object(forKey: "mone.retention.index") as? Int ?? 4, 0), 4)

        hideMenuBarIcon = defaults.bool(forKey: "mone.hideStatusItem")
        // 开机启动以系统登录项状态为准。
        let loginStatus = SMAppService.mainApp.status
        launchAtLogin = loginStatus == .enabled || loginStatus == .requiresApproval
        finderMenuEnabled = defaults.object(forKey: "mone.finder.menuEnabled") as? Bool ?? true
        finderNewFileEnabled = defaults.object(forKey: "mone.finder.newFile") as? Bool ?? true
        finderTerminalEnabled = defaults.object(forKey: "mone.finder.terminal") as? Bool ?? true
    }

    var syncSettings: SyncSettings {
        SyncSettings(enabled: enabled, code: code, deviceName: deviceName)
    }

    var retentionMaxAge: TimeInterval? {
        guard let days = Self.retentionDays[retentionIndex] else { return nil }
        return TimeInterval(days) * 86_400
    }

    var hotKeyDisplay: String {
        var text = ""
        if hotKeyModifiers & 4096 != 0 { text += "⌃" }
        if hotKeyModifiers & 2048 != 0 { text += "⌥" }
        if hotKeyModifiers & 512 != 0 { text += "⇧" }
        if hotKeyModifiers & 256 != 0 { text += "⌘" }
        text += Self.keyLabel(for: hotKeyKeyCode)
        return text
    }

    func save() {
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        code = normalized
        defaults.set(enabled, forKey: "qclip.syncEnabled")
        defaults.set(normalized, forKey: "qclip.syncCode")
        defaults.set(deviceName, forKey: "qclip.deviceName")
        defaults.set(Int(hotKeyKeyCode), forKey: "mone.hotKey.keyCode")
        defaults.set(Int(hotKeyModifiers), forKey: "mone.hotKey.modifiers")
        defaults.set(retentionIndex, forKey: "mone.retention.index")
        saveGeneral()
    }

    // 开关类设置即时生效，单独持久化，不依赖「保存并应用」。
    func saveGeneral() {
        defaults.set(hideMenuBarIcon, forKey: "mone.hideStatusItem")
        defaults.set(finderMenuEnabled, forKey: "mone.finder.menuEnabled")
        defaults.set(finderNewFileEnabled, forKey: "mone.finder.newFile")
        defaults.set(finderTerminalEnabled, forKey: "mone.finder.terminal")
    }

    static func randomCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<8).map { _ in alphabet.randomElement()! })
    }

    private static let keyNames: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[",
        34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\",
        43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "空格",
        36: "↩", 51: "⌫", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    private static func keyLabel(for keyCode: UInt32) -> String {
        keyNames[keyCode] ?? "键\(keyCode)"
    }
}
