@preconcurrency import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import MoneCore
import ServiceManagement
import SwiftUI

private final class BoardPanel: NSPanel {
    var handleKeyDown: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if handleKeyDown?(event) == true { return }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleKeyDown?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

private final class BoardHostingView<Content: View>: NSHostingView<Content> {
    // 面板不抢焦点时，第一次点击也要直接落到卡片/按钮上。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let appSettings = AppSettings()
    private let store = HistoryStore()
    private lazy var categoryStore = CategoryStore(directory: store.directory)
    private let monitor = ClipboardMonitor()
    private let hotKey = HotKeyManager()
    private let escHotKey = HotKeyManager(signature: 0x4D4F4E45)
    private let boardKeyTap = BoardNavigationTap()
    private let contentModel = ContentModel()

    private var sync: LanSync!
    private var statusItem: NSStatusItem!
    private var boardPanel: BoardPanel!
    private var settingsWindow: NSWindow?
    private var activity: NSObjectProtocol?
    private var eventMonitors: [Any] = []
    private var isHiding = false
    private var previousApp: NSRunningApplication?
    private var didPromptAccessibility = false
    private weak var cachedBoardScrollView: NSScrollView?
    private var cancellables = Set<AnyCancellable>()

    private let boardHeight: CGFloat = 300

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let existing = otherRunningInstance() {
            DistributedNotificationCenter.default().postNotificationName(
                .moneShowBoard,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            existing.activate(options: [])
            NSApp.terminate(nil)
            return
        }

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleShowBoardNotification),
            name: .moneShowBoard,
            object: nil
        )

        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiated,
            reason: "Mone clipboard monitoring"
        )

        sync = LanSync(deviceID: appSettings.deviceID, settings: appSettings.syncSettings)
        sync.onClip = { [weak self] clip in
            self?.applyRemote(clip)
        }

        monitor.onText = { [weak self] text in
            self?.handleLocalText(text)
        }
        monitor.onImage = { [weak self] data in
            self?.handleLocalImage(data)
        }

        configureStatusItem()
        statusItem.isVisible = !appSettings.hideMenuBarIcon
        writeFinderConfig()
        configureBoardPanel()
        configureHotKey()
        monitor.start()
        sync.start()
        store.applyRetention(maxAge: appSettings.retentionMaxAge)

        if !UserDefaults.standard.bool(forKey: "qclip.didOnboard") {
            UserDefaults.standard.set(true, forKey: "qclip.didOnboard")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.showBoard()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        sync.stop()
        removeEventMonitors()
        DistributedNotificationCenter.default().removeObserver(self)
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
        }
    }

    private func otherRunningInstance() -> NSRunningApplication? {
        let identifier = Bundle.main.bundleIdentifier ?? "com.local.qclip"
        let current = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication
            .runningApplications(withBundleIdentifier: identifier)
            .first { $0.processIdentifier != current }
    }

    @objc private func handleShowBoardNotification() {
        showBoard()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    // MARK: - UI

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = Self.menuBarIcon()
            button.target = self
            button.action = #selector(toggleBoard)
            button.toolTip = "Mone（\(appSettings.hotKeyDisplay)）"
        }
    }

    // 与 App 图标一致的 "O 包裹 m" 标记，模板图随菜单栏明暗自适应。
    private static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 2.5, dy: 2.5))
            ring.lineWidth = 1.5
            NSColor.black.setStroke()
            ring.stroke()

            let text = NSAttributedString(
                string: "m",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 8.5, weight: .bold),
                    .foregroundColor: NSColor.black
                ]
            )
            let size = text.size()
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            return true
        }
        image.isTemplate = true
        return image
    }

    private func configureBoardPanel() {
        boardPanel = BoardPanel(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: boardHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        boardPanel.isFloatingPanel = true
        boardPanel.level = .floating
        boardPanel.isOpaque = false
        boardPanel.backgroundColor = .clear
        boardPanel.hasShadow = true
        boardPanel.hidesOnDeactivate = false
        boardPanel.isMovable = false
        boardPanel.animationBehavior = .none
        boardPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        boardPanel.handleKeyDown = { [weak self] event in
            self?.handleBoardKeyDown(event) ?? false
        }
        boardPanel.contentView = BoardHostingView(
            rootView: ContentView(
                model: contentModel,
                store: store,
                sync: sync,
                categories: categoryStore,
                onCopy: { [weak self] item in self?.copyItem(item) },
                onOpenSettings: { [weak self] in self?.showSettings() },
                onClear: { [weak self] in self?.store.clearUnpinned() },
                onQuit: { NSApp.terminate(nil) },
                onCreateCategory: { [weak self] in self?.promptNewCategory() },
                onEditCategoryColor: { [weak self] category in self?.editCategoryColor(category) }
            )
        )
    }

    @discardableResult
    private func handleBoardKeyDown(_ event: NSEvent) -> Bool {
        if contentModel.editingItemID != nil || contentModel.isSearching {
            return false
        }
        switch Int(event.keyCode) {
        case kVK_Escape:
            hideBoard()
            return true
        case kVK_LeftArrow:
            moveBoardSelection(by: -1)
            return true
        case kVK_RightArrow:
            moveBoardSelection(by: 1)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            confirmBoardSelection()
            return true
        case kVK_Tab:
            let forward = !event.modifierFlags.contains(.shift)
            moveBoardTab(by: forward ? 1 : -1)
            return true
        default:
            return false
        }
    }

    private func configureHotKey() {
        hotKey.onPress = { [weak self] in
            self?.toggleBoard()
        }
        hotKey.register(
            keyCode: appSettings.hotKeyKeyCode,
            modifiers: appSettings.hotKeyModifiers
        )
        // 面板显示期间单独拦截 Esc：面板不抢焦点时也能关闭。
        escHotKey.onPress = { [weak self] in
            guard let self, self.contentModel.editingItemID == nil else { return }
            self.hideBoard()
        }
        boardKeyTap.onLeft = { [weak self] in
            self?.moveBoardSelection(by: -1)
        }
        boardKeyTap.onRight = { [weak self] in
            self?.moveBoardSelection(by: 1)
        }
        boardKeyTap.onReturn = { [weak self] in
            self?.confirmBoardSelection()
        }
        boardKeyTap.onTab = { [weak self] forward in
            self?.moveBoardTab(by: forward ? 1 : -1)
        }
        // 名字就地编辑 / 搜索期间把方向键和 Esc 还给输入框。
        Publishers.CombineLatest(contentModel.$editingItemID, contentModel.$isSearching)
            .dropFirst()
            .sink { [weak self] editingID, isSearching in
                guard let self, self.boardPanel.isVisible else { return }
                let allowNav = editingID == nil && !isSearching
                self.boardKeyTap.setEnabled(allowNav)
                if editingID == nil {
                    self.escHotKey.register(keyCode: UInt32(kVK_Escape), modifiers: 0)
                } else {
                    self.escHotKey.unregister()
                }
            }
            .store(in: &cancellables)
    }

    private func moveBoardSelection(by delta: Int) {
        guard boardPanel.isVisible,
              contentModel.editingItemID == nil,
              !contentModel.isSearching else { return }
        contentModel.moveSelection(by: delta, in: store)
    }

    private func moveBoardTab(by delta: Int) {
        guard boardPanel.isVisible,
              contentModel.editingItemID == nil,
              !contentModel.isSearching else { return }
        contentModel.moveTab(by: delta, categories: categoryStore.categories, store: store)
    }

    private func confirmBoardSelection() {
        guard boardPanel.isVisible,
              contentModel.editingItemID == nil,
              !contentModel.isSearching,
              let item = contentModel.selectedItem(in: store) else { return }
        copyItem(item)
    }

    private func targetScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func boardFrame(for screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        return NSRect(x: visible.minX, y: visible.minY, width: visible.width, height: boardHeight)
    }

    @objc private func toggleBoard() {
        if boardPanel.isVisible {
            hideBoard()
        } else {
            showBoard()
        }
    }

    private func showBoard() {
        guard !boardPanel.isVisible, !isHiding else { return }
        contentModel.isSearching = false
        contentModel.query = ""
        contentModel.editingItemID = nil
        // 每次唤出都回到第一项，并重置滚动，避免停在很早之前的卡片上。
        contentModel.selectFirstItem(in: store)
        contentModel.boardSession &+= 1
        capturePreviousApp()
        let screen = targetScreen()
        let target = boardFrame(for: screen)
        var start = target
        start.origin.y -= boardHeight + 24

        boardPanel.setFrame(start, display: false)
        boardPanel.alphaValue = 0
        // 不夺取键盘焦点，原应用光标保持；←→↩ 靠辅助功能 event tap（与自动粘贴同一权限）。
        boardPanel.orderFrontRegardless()
        installEventMonitors()
        escHotKey.register(keyCode: UInt32(kVK_Escape), modifiers: 0)
        startBoardNavigation()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            boardPanel.animator().setFrame(target, display: true)
            boardPanel.animator().alphaValue = 1
        }
    }

    private func startBoardNavigation() {
        if boardKeyTap.start() {
            boardKeyTap.setEnabled(contentModel.editingItemID == nil && !contentModel.isSearching)
            return
        }
        // 无辅助功能时建不了 tap：临时成为 key，至少能左右选。不在这里弹系统授权框，避免每次开面板都弹。
        boardPanel.makeKey()
        if let contentView = boardPanel.contentView {
            boardPanel.makeFirstResponder(contentView)
        }
    }

    /// - Parameter prompt: 仅在本进程生命周期内弹一次系统授权；已授权或已提示过则不再弹。
    private func ensureAccessibility(prompt: Bool) -> Bool {
        if AXIsProcessTrusted() { return true }
        guard prompt, !didPromptAccessibility else { return false }
        didPromptAccessibility = true
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 面板收起前保存正在编辑的名字，避免输入内容丢失。
    private func commitActiveRename() {
        guard let id = contentModel.editingItemID else { return }
        if let item = store.items.first(where: { $0.id == id }) {
            store.rename(item, to: contentModel.editingName)
        }
        contentModel.editingItemID = nil
    }

    // 面板不激活 Mone，保留原应用为当前应用，光标不会消失。
    private func capturePreviousApp() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return
        }
        previousApp = front
    }

    private func hideBoard() {
        guard boardPanel.isVisible, !isHiding else { return }
        commitActiveRename()
        isHiding = true
        escHotKey.unregister()
        boardKeyTap.stop()
        contentModel.selectedItemID = nil
        contentModel.clearDragState()
        cachedBoardScrollView = nil
        removeEventMonitors()
        var target = boardPanel.frame
        target.origin.y -= boardHeight + 24

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            boardPanel.animator().setFrame(target, display: true)
            boardPanel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.boardPanel.orderOut(nil)
                self.boardPanel.alphaValue = 1
                self.isHiding = false
            }
        }
    }

    private func installEventMonitors() {
        removeEventMonitors()
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self else { return event }
            return self.handleBoardKeyDown(event) ? nil : event
        }) {
            eventMonitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.boardPanel.isVisible else { return }
                let location = NSEvent.mouseLocation
                if self.boardPanel.frame.contains(location) { return }
                if let screen = self.boardPanel.screen ?? NSScreen.main,
                   location.y >= screen.visibleFrame.maxY {
                    return
                }
                self.hideBoard()
            }
        }) {
            eventMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            guard let self else { return event }
            // 触控板横向手势走原生滚动，避免和手动映射抢事件。
            if event.hasPreciseScrollingDeltas, abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) {
                return event
            }
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let precise = event.hasPreciseScrollingDeltas
            let consumed = MainActor.assumeIsolated {
                self.scrollBoard(dx: dx, dy: dy, precise: precise)
            }
            return consumed ? nil : event
        }) {
            eventMonitors.append(local)
        }
    }

    // 鼠标滚轮 / 触控板纵向滑动时映射为横向滚动；横向手势仍交给系统。
    private func scrollBoard(dx: CGFloat, dy: CGFloat, precise: Bool) -> Bool {
        guard boardPanel.isVisible else { return false }
        guard abs(dy) > abs(dx), dy != 0 else { return false }
        guard let scrollView = horizontalBoardScrollView() else { return false }
        let clip = scrollView.contentView
        let documentWidth = scrollView.documentView?.frame.width ?? 0
        let maxX = max(0, documentWidth - clip.bounds.width)
        guard maxX > 0 else { return false }

        // 触控板：1:1；鼠标滚轮：放大步长。动量阶段同样走这里，保持连贯。
        let factor: CGFloat = precise ? 1 : 36
        let x = min(max(0, clip.bounds.origin.x - dy * factor), maxX)

        // 关闭隐式动画，避免每帧 ease 造成拖沓感。
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        clip.setBoundsOrigin(NSPoint(x: x, y: clip.bounds.origin.y))
        scrollView.reflectScrolledClipView(clip)
        NSAnimationContext.endGrouping()
        return true
    }

    private func horizontalBoardScrollView() -> NSScrollView? {
        if let cached = cachedBoardScrollView, cached.window != nil {
            return cached
        }
        guard let root = boardPanel.contentView else { return nil }
        let found = firstHorizontalScrollView(in: root)
        cachedBoardScrollView = found
        return found
    }

    private func firstHorizontalScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView {
            let documentWidth = scrollView.documentView?.frame.width ?? 0
            // 横向板：文档更宽，或尚未完成布局时也先缓存第一个 ScrollView。
            if documentWidth > scrollView.contentView.bounds.width + 1
                || scrollView.contentView.bounds.width > 0 {
                return scrollView
            }
        }
        for subview in view.subviews {
            if let found = firstHorizontalScrollView(in: subview) {
                return found
            }
        }
        return nil
    }

    private func removeEventMonitors() {
        for monitor in eventMonitors {
            NSEvent.removeMonitor(monitor)
        }
        eventMonitors.removeAll()
    }

    private func showSettings() {
        hideBoard()
        // 设置窗口打开期间暂停全局快捷键，避免录制时误触。
        hotKey.unregister()

        if settingsWindow == nil {
            let view = SettingsView(
                settings: appSettings,
                sync: sync,
                onApply: { [weak self] in self?.applySettings() },
                onHotKeyChanged: { [weak self] in self?.applyHotKey() },
                onClearHistory: { [weak self] in self?.store.clearAll() },
                onHideMenuBarChanged: { [weak self] hidden in
                    self?.statusItem.isVisible = !hidden
                },
                onLaunchAtLoginChanged: { [weak self] enabled in
                    self?.applyLaunchAtLogin(enabled)
                },
                onFinderMenuChanged: { [weak self] enabled in
                    self?.applyFinderExtension(enabled)
                },
                onFinderItemsChanged: { [weak self] in
                    self?.writeFinderConfig()
                }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Mone 设置"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.isMovableByWindowBackground = true
            window.contentViewController = NSHostingController(rootView: view)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        settingsWindow = nil
        hotKey.register(keyCode: appSettings.hotKeyKeyCode, modifiers: appSettings.hotKeyModifiers)
    }

    // MARK: - 启动项与 Finder 扩展

    private func applyLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                }
                if service.status == .requiresApproval {
                    presentAlert(
                        title: "需要在系统设置中允许",
                        message: "请在 系统设置 → 通用 → 登录项与扩展 中允许 Mone 开机启动。"
                    )
                }
            } else if service.status != .notRegistered {
                try service.unregister()
            }
        } catch {
            appSettings.launchAtLogin = service.status == .enabled || service.status == .requiresApproval
            presentAlert(title: "无法修改开机启动", message: error.localizedDescription)
        }
    }

    private func applyFinderExtension(_ enabled: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = ["-e", enabled ? "use" : "ignore", "-i", "com.local.mone.finder"]
        do {
            try process.run()
        } catch {
            appSettings.finderMenuEnabled = !enabled
            presentAlert(title: "无法修改 Finder 扩展", message: error.localizedDescription)
            return
        }
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            appSettings.finderMenuEnabled = !enabled
            presentAlert(title: "无法修改 Finder 扩展", message: "pluginkit 退出码 \(process.terminationStatus)")
        }
    }

    // 扩展在沙盒内运行，通过它自己的容器共享菜单开关。
    private func writeFinderConfig() {
        let payload: [String: Bool] = [
            "newFile": appSettings.finderNewFileEnabled,
            "terminal": appSettings.finderTerminalEnabled
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Containers/com.local.mone.finder/Data/Library/Preferences/mone-finder.json")
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url)
    }

    private func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    // MARK: - Finder 右键

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "mone" {
            handleMoneURL(url)
        }
    }

    private func handleMoneURL(_ url: URL) {
        guard let command = url.host?.lowercased(),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let items = components.queryItems ?? []
        func path(_ name: String) -> String? {
            items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard var directory = path("targeted").map({ URL(fileURLWithPath: $0) }) else { return }
        // 右键的是单个文件夹时，以该文件夹为目标。
        if let selected = path("selected") {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: selected, isDirectory: &isDirectory), isDirectory.boolValue {
                directory = URL(fileURLWithPath: selected)
            }
        }

        switch command {
        case "newfile":
            promptNewFile(in: directory)
        case "terminal":
            openTerminal(at: directory)
        default:
            break
        }
    }

    private func promptNewFile(in directory: URL) {
        guard let name = runCompactPrompt(initialValue: "未命名.txt",
                                          placeholder: "文件名",
                                          confirmTitle: "创建") else { return }
        guard !name.contains("/") else {
            NSSound.beep()
            return
        }

        let url = directory.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: Data()) else {
                NSSound.beep()
                return
            }
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// 精简输入面板：只有输入框和取消 / 确认按钮。
    private func runCompactPrompt(initialValue: String,
                                  placeholder: String,
                                  confirmTitle: String) -> String? {
        NSApp.activate(ignoringOtherApps: true)

        let width: CGFloat = 300
        let height: CGFloat = 92
        let panel = NewFilePanel(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                 styleMask: [.borderless],
                                 backing: .buffered,
                                 defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .modalPanel
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear

        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5
        container.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor
        panel.contentView = container

        let background = NSVisualEffectView(frame: container.bounds)
        background.autoresizingMask = [.width, .height]
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        container.addSubview(background)

        let field = NSTextField(frame: NSRect(x: 16, y: 50, width: width - 32, height: 24))
        field.stringValue = initialValue
        field.placeholderString = placeholder
        field.font = .systemFont(ofSize: 13)
        field.target = self
        field.action = #selector(confirmNewFilePanel)
        background.addSubview(field)

        let confirmButton = PillButton(title: confirmTitle, target: self, action: #selector(confirmNewFilePanel))
        confirmButton.frame = NSRect(x: width - 16 - 130, y: 10, width: 130, height: 30)
        stylePill(confirmButton, background: .controlAccentColor, foreground: .white)
        confirmButton.keyEquivalent = "\r"
        background.addSubview(confirmButton)

        let cancelButton = PillButton(title: "取消", target: self, action: #selector(cancelNewFilePanel))
        cancelButton.frame = NSRect(x: 16, y: 10, width: 130, height: 30)
        stylePill(cancelButton, background: NSColor.labelColor.withAlphaComponent(0.07), foreground: .labelColor)
        cancelButton.keyEquivalent = "\u{1b}"
        background.addSubview(cancelButton)

        let mouseScreen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = mouseScreen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: visible.midX - width / 2,
                                         y: visible.midY - height / 2))
        } else {
            panel.center()
        }

        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        field.selectText(nil)

        let response = NSApp.runModal(for: panel)
        panel.orderOut(nil)

        guard response == .OK else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            NSSound.beep()
            return nil
        }
        return value
    }

    private func stylePill(_ button: NSButton, background: NSColor, foreground: NSColor) {
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 15
        button.layer?.cornerCurve = .continuous
        button.layer?.backgroundColor = background.cgColor

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        button.attributedTitle = NSAttributedString(
            string: button.title,
            attributes: [
                .foregroundColor: foreground,
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .paragraphStyle: paragraph
            ]
        )
    }

    @objc private func confirmNewFilePanel() {
        NSApp.stopModal(withCode: .OK)
    }

    @objc private func cancelNewFilePanel() {
        NSApp.stopModal(withCode: .cancel)
    }

    private func openTerminal(at directory: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let iTerm = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2")
        let app = iTerm ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([directory], withApplicationAt: app, configuration: configuration) { _, _ in }
    }

    // MARK: - Clipboard

    private func handleLocalText(_ text: String) {
        guard let item = store.addText(text) else { return }
        broadcast(item)
    }

    private func handleLocalImage(_ data: Data) {
        guard let item = store.addImage(data) else { return }
        broadcast(item)
    }

    private func applyRemote(_ clip: WireClip) {
        guard let item = store.receive(clip) else { return }
        store.copyToPasteboard(item)
        monitor.markHandled()
    }

    private func copyItem(_ item: ClipItem) {
        store.copyToPasteboard(item)
        store.touch(item)
        monitor.markHandled()
        broadcast(item)

        let target = previousApp ?? NSWorkspace.shared.frontmostApplication.flatMap { app in
            (app.bundleIdentifier != Bundle.main.bundleIdentifier
                && app.processIdentifier != ProcessInfo.processInfo.processIdentifier) ? app : nil
        }
        previousApp = nil
        hideBoard()

        // 等面板收起后把焦点还给原应用，再模拟 ⌘V 粘贴到原光标处。
        // macOS 14+ 必须用 yieldActivation，旧的 activateIgnoringOtherApps 已无效。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            if let target {
                NSApp.yieldActivation(to: target)
                _ = target.activate(from: .current, options: [.activateAllWindows])
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                self?.postPasteShortcut()
            }
        }
    }

    private func postPasteShortcut() {
        // 内容已在剪贴板；无辅助功能时不反复弹窗/打开设置，面板上的警告图标可点去授权。
        guard ensureAccessibility(prompt: true) else { return }

        let source = CGEventSource(stateID: .combinedSessionState)
        let keyV = CGKeyCode(kVK_ANSI_V)
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private func promptNewCategory() {
        hideBoard()

        guard let name = runCompactPrompt(initialValue: "",
                                          placeholder: "分类名称，例如 git",
                                          confirmTitle: "创建"),
              let category = categoryStore.add(name: name) else {
            return
        }
        contentModel.tab = .category(category.id)
        showBoard()
    }

    private func editCategoryColor(_ category: ClipCategory) {
        hideBoard()

        let alert = NSAlert()
        alert.messageText = "修改分类颜色"
        alert.informativeText = "为「\(category.name)」选择一个新颜色。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        let well = NSColorWell(frame: NSRect(x: 0, y: 0, width: 44, height: 26))
        well.color = NSColor(hex: category.colorHex) ?? .systemBlue
        alert.accessoryView = well

        NSApp.activate(ignoringOtherApps: true)
        let confirmed = alert.runModal() == .alertFirstButtonReturn
        if confirmed {
            categoryStore.setColor(hex: well.color.hexString, for: category)
        }
        showBoard()
    }

    private func broadcast(_ item: ClipItem) {
        let source = appSettings.deviceName
        switch item.kind {
        case .text:
            guard let text = item.text else { return }
            sync.broadcast(
                WireClip(
                    kind: .text,
                    text: text,
                    createdAt: item.createdAt,
                    sourceDevice: source,
                    hash: item.hash
                )
            )
        case .image:
            guard let data = store.imageData(for: item), data.count <= 6 * 1024 * 1024 else { return }
            sync.broadcast(
                WireClip(
                    kind: .image,
                    imageBase64: data.base64EncodedString(),
                    createdAt: item.createdAt,
                    sourceDevice: source,
                    hash: item.hash
                )
            )
        }
    }

    // MARK: - Settings

    private func applySettings() {
        appSettings.save()
        sync.update(settings: appSettings.syncSettings)
        store.applyRetention(maxAge: appSettings.retentionMaxAge)
    }

    private func applyHotKey() {
        appSettings.save()
        statusItem.button?.toolTip = "Mone（\(appSettings.hotKeyDisplay)）"
        guard !hotKey.register(keyCode: appSettings.hotKeyKeyCode, modifiers: appSettings.hotKeyModifiers) else {
            return
        }
        let alert = NSAlert()
        alert.messageText = "快捷键不可用"
        alert.informativeText = "这个组合键可能已被系统或其他应用占用，请换一个。"
        alert.runModal()
    }
}

// 无边框面板默认不能成为 key window，新建文件输入框需要。
private final class NewFilePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// 自绘胶囊按钮：按下时轻微变淡，给出点击反馈。
private final class PillButton: NSButton {
    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        alphaValue = flag ? 0.7 : 1
    }
}

private extension NSColor {
    convenience init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    var hexString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "#2F80ED" }
        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

private extension Notification.Name {
    static let moneShowBoard = Notification.Name("com.local.mone.showBoard")
}
