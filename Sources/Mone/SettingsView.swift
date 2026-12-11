import AppKit
import MoneCore
import SwiftUI

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "通用"
    case clipboard = "剪贴板"
    case finder = "右键菜单"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .clipboard: return "doc.on.clipboard"
        case .finder: return "cursorarrow.click"
        }
    }
}

private final class SettingsNavigation: ObservableObject {
    @Published var section: SettingsSection = .general
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var sync: LanSync
    var onApply: () -> Void
    var onHotKeyChanged: () -> Void
    var onClearHistory: () -> Void
    var onHideMenuBarChanged: (Bool) -> Void
    var onLaunchAtLoginChanged: (Bool) -> Void
    var onFinderMenuChanged: (Bool) -> Void
    var onFinderItemsChanged: () -> Void

    @ObservedObject private var nav = SettingsNavigation()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 180)
                .frame(maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(width: 620, height: 560)
        .ignoresSafeArea()
        .alert("删除全部历史记录？", isPresented: $settings.confirmingDeleteHistory) {
            Button("删除", role: .destructive) { onClearHistory() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法恢复，置顶记录也会一并删除。")
        }
        .onDisappear { endRecording() }
    }

    // MARK: - 左侧导航

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(SettingsSection.allCases) { section in
                sidebarRow(section)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 42)
        .padding(.bottom, 12)
    }

    private func sidebarRow(_ section: SettingsSection) -> some View {
        let selected = nav.section == section
        return Button {
            nav.section = section
        } label: {
            HStack(spacing: 8) {
                Image(systemName: section.icon)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                Text(section.rawValue)
                    .font(.system(size: 13))
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.accentColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 右侧内容

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(nav.section.rawValue)
                    .font(.system(size: 17, weight: .semibold))
                switch nav.section {
                case .general:
                    generalPane
                case .clipboard:
                    clipboardPane
                case .finder:
                    finderPane
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 通用

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            groupBox {
                toggleRow("开机自动启动", isOn: $settings.launchAtLogin)
                    .onChange(of: settings.launchAtLogin) { _, enabled in
                        onLaunchAtLoginChanged(enabled)
                    }
                Divider().padding(.leading, 12)
                toggleRow("隐藏菜单栏图标", isOn: $settings.hideMenuBarIcon)
                    .onChange(of: settings.hideMenuBarIcon) { _, hidden in
                        settings.saveGeneral()
                        onHideMenuBarChanged(hidden)
                    }
            }
            caption("隐藏图标后仍可用全局快捷键呼出面板，再从面板内打开设置。开机启动由系统登录项管理，可能需要在系统设置中允许。")
        }
    }

    // MARK: - 右键菜单

    private var finderPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            groupBox {
                toggleRow("启用 Finder 右键菜单", isOn: $settings.finderMenuEnabled)
                    .onChange(of: settings.finderMenuEnabled) { _, enabled in
                        settings.saveGeneral()
                        onFinderMenuChanged(enabled)
                    }
                Divider().padding(.leading, 12)
                toggleRow("显示「新建文件」", isOn: $settings.finderNewFileEnabled)
                    .disabled(!settings.finderMenuEnabled)
                    .onChange(of: settings.finderNewFileEnabled) { _, _ in
                        settings.saveGeneral()
                        onFinderItemsChanged()
                    }
                Divider().padding(.leading, 12)
                toggleRow("显示「进入 iTerm2 命令行」", isOn: $settings.finderTerminalEnabled)
                    .disabled(!settings.finderMenuEnabled)
                    .onChange(of: settings.finderTerminalEnabled) { _, _ in
                        settings.saveGeneral()
                        onFinderItemsChanged()
                    }
            }
            caption("在 Finder 中右键文件夹或文件时，菜单里会出现以上入口。关闭总开关会停用 Finder 扩展；若未生效，请检查系统设置 → 通用 → 登录项与扩展中的 MoneFinder。")
        }
    }

    // MARK: - 剪贴板

    private var clipboardPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            groupBox {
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
                .padding(.horizontal, 12)
                .frame(height: 40)

                Divider().padding(.leading, 12)

                VStack(alignment: .leading, spacing: 8) {
                    Text("保留历史")
                        .font(.system(size: 12, weight: .semibold))
                    Slider(value: retentionBinding, in: 0...4, step: 1)
                    GeometryReader { geo in
                        let inset: CGFloat = 8
                        ForEach(0..<AppSettings.retentionTitles.count, id: \.self) { index in
                            Text(AppSettings.retentionTitles[index])
                                .font(.system(size: 11))
                                .foregroundStyle(index == settings.retentionIndex ? Color.primary : Color.secondary)
                                .fixedSize()
                                .position(
                                    x: inset + (geo.size.width - inset * 2)
                                        * CGFloat(index) / CGFloat(AppSettings.retentionTitles.count - 1),
                                    y: geo.size.height / 2
                                )
                        }
                    }
                    .frame(height: 14)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider().padding(.leading, 12)

                HStack(alignment: .top, spacing: 8) {
                    caption("超期记录在保存设置或下次启动时清理，置顶记录不受影响。")
                    Spacer(minLength: 0)
                    Button("删除历史…") { settings.confirmingDeleteHistory = true }
                        .padding(.top, 1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }

            Text("局域网同步")
                .font(.system(size: 12, weight: .semibold))
                .padding(.top, 2)

            groupBox {
                toggleRow("启用局域网同步", isOn: $settings.enabled)
                Divider().padding(.leading, 12)
                HStack(spacing: 8) {
                    Text("同步码")
                    Spacer()
                    TextField("8 位同步码", text: $settings.code)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                    Button("随机生成") {
                        settings.code = AppSettings.randomCode()
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                Divider().padding(.leading, 12)
                HStack(spacing: 8) {
                    Text("设备名称")
                    Spacer()
                    TextField("设备名称", text: $settings.deviceName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                Divider().padding(.leading, 12)
                HStack(spacing: 8) {
                    Text("设备 ID")
                    Spacer()
                    Text(settings.deviceID.prefix(8))
                        .foregroundStyle(.secondary)
                        .monospaced()
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
            }

            statusGroup

            footer("快捷键修改后立即生效。两台 Mac 需填写相同同步码，并连接同一个 Wi-Fi。")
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

    // MARK: - 局域网同步

    private var statusGroup: some View {
        groupBox {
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
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 组件

    private func groupBox<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.9), lineWidth: 0.5)
        )
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func footer(_ hint: String) -> some View {
        HStack {
            Text(hint)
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
