import AppKit
import MoneCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var sync: LanSync
    var onApply: () -> Void
    var onHotKeyChanged: () -> Void
    var onClearHistory: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                clipboardSection
                syncSection
                localSection
                statusSection
                footer
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 500, height: 640)
        .alert("删除全部历史记录？", isPresented: $settings.confirmingDeleteHistory) {
            Button("删除", role: .destructive) { onClearHistory() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法恢复，置顶记录也会一并删除。")
        }
        .onDisappear { endRecording() }
    }

    // MARK: - 剪贴板

    private var clipboardSection: some View {
        GroupBox("剪贴板") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("全局快捷键")
                    Spacer()
                    Button {
                        if settings.isRecordingHotKey {
                            endRecording()
                        } else {
                            beginRecording()
                        }
                    } label: {
                        Text(settings.isRecordingHotKey ? "请按下组合键…" : settings.hotKeyDisplay)
                            .frame(minWidth: 76)
                    }
                    .buttonStyle(.bordered)
                    .help("点击后按下新的组合键，Esc 取消")
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("保留历史")
                        .font(.system(size: 12, weight: .semibold))
                    Slider(value: retentionBinding, in: 0...4, step: 1)
                    HStack(spacing: 0) {
                        ForEach(0..<AppSettings.retentionTitles.count, id: \.self) { index in
                            Text(AppSettings.retentionTitles[index])
                                .font(.system(size: 11))
                                .foregroundStyle(index == settings.retentionIndex ? Color.primary : Color.secondary)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    Divider()
                    HStack(spacing: 8) {
                        Text("超期记录在保存设置或下次启动时清理，置顶记录不受影响。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("删除历史…") { settings.confirmingDeleteHistory = true }
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var retentionBinding: Binding<Double> {
        Binding(
            get: { Double(settings.retentionIndex) },
            set: { settings.retentionIndex = Int($0.rounded()) }
        )
    }

    private func beginRecording() {
        guard settings.hotKeyMonitor == nil else { return }
        settings.isRecordingHotKey = true
        settings.hotKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                endRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard !flags.isEmpty else {
                NSSound.beep()
                return nil
            }
            settings.hotKeyKeyCode = UInt32(event.keyCode)
            settings.hotKeyModifiers = carbonModifiers(from: flags)
            endRecording()
            onHotKeyChanged()
            return nil
        }
    }

    private func endRecording() {
        if let monitor = settings.hotKeyMonitor {
            NSEvent.removeMonitor(monitor)
            settings.hotKeyMonitor = nil
        }
        settings.isRecordingHotKey = false
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var value: UInt32 = 0
        if flags.contains(.command) { value |= 256 }
        if flags.contains(.shift) { value |= 512 }
        if flags.contains(.option) { value |= 2048 }
        if flags.contains(.control) { value |= 4096 }
        return value
    }

    // MARK: - 同步

    private var syncSection: some View {
        GroupBox("局域网剪贴板同步") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("启用局域网同步", isOn: $settings.enabled)

                HStack(spacing: 8) {
                    Text("同步码")
                        .frame(width: 52, alignment: .leading)
                    TextField("8 位同步码", text: $settings.code)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                    Button("随机生成") {
                        settings.code = AppSettings.randomCode()
                    }
                }

                Text("两台 Mac 需填写相同同步码，并连接同一个 Wi-Fi。首次连接时 macOS 会请求本地网络权限，请允许。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var localSection: some View {
        GroupBox("本机") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("设备名称")
                        .frame(width: 52, alignment: .leading)
                    TextField("设备名称", text: $settings.deviceName)
                        .textFieldStyle(.roundedBorder)
                }
                Text("设备 ID：\(settings.deviceID.prefix(8))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var statusSection: some View {
        GroupBox("状态") {
            VStack(alignment: .leading, spacing: 6) {
                if sync.isRunning {
                    Label(
                        sync.connectedPeers.isEmpty
                            ? "同步已开启，等待其他 Mac"
                            : "已连接：\(sync.connectedPeers.joined(separator: "、"))",
                        systemImage: sync.connectedPeers.isEmpty ? "wifi" : "checkmark.circle.fill"
                    )
                } else {
                    Label("同步未开启", systemImage: "wifi.slash")
                }
                if let error = sync.lastError {
                    Text(error)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.caption)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        HStack {
            Text("快捷键修改后立即生效")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("保存并应用") {
                onApply()
            }
            .keyboardShortcut(.defaultAction)
        }
    }
}
