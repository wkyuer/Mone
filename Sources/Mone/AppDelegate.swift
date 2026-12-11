@preconcurrency import AppKit
import ApplicationServices
import Carbon.HIToolbox
import MoneCore
import SwiftUI

private final class BoardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class BoardHostingView<Content: View>: NSHostingView<Content> {
    // 面板不抢焦点时，第一次点击也要直接落到卡片/按钮上。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let appSettings = AppSettings()
    private let store = HistoryStore()
    private lazy var categoryStore = CategoryStore(directory: store.directory)
    private let monitor = ClipboardMonitor()
    private let hotKey = HotKeyManager()
    private let escHotKey = HotKeyManager(signature: 0x4D4F4E45)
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
            self?.hideBoard()
        }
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
        capturePreviousApp()
        let screen = targetScreen()
        let target = boardFrame(for: screen)
        var start = target
        start.origin.y -= boardHeight + 24

        boardPanel.setFrame(start, display: false)
        boardPanel.alphaValue = 0
        // 只显示、不夺取键盘焦点，原应用的光标保持闪烁；点击面板后才成为 key window。
        boardPanel.orderFrontRegardless()
        installEventMonitors()
        escHotKey.register(keyCode: UInt32(kVK_Escape), modifiers: 0)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            boardPanel.animator().setFrame(target, display: true)
            boardPanel.animator().alphaValue = 1
        }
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
        isHiding = true
        escHotKey.unregister()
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
            if event.keyCode == 53 {
                self.hideBoard()
                return nil
            }
            return event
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
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let precise = event.hasPreciseScrollingDeltas
            let consumed = MainActor.assumeIsolated {
                self?.scrollBoard(dx: dx, dy: dy, precise: precise) ?? false
            }
            return consumed ? nil : event
        }) {
            eventMonitors.append(local)
        }
    }

    // 鼠标滚轮纵向滚动时，把卡片横向列表一起滚动（触控板横向滑动保持原生行为）。
    private func scrollBoard(dx: CGFloat, dy: CGFloat, precise: Bool) -> Bool {
        guard boardPanel.isVisible else { return false }
        guard abs(dy) > abs(dx), dy != 0 else { return false }
        guard let scrollView = horizontalBoardScrollView() else { return false }
        let clip = scrollView.contentView
        let maxX = max(0, (scrollView.documentView?.frame.width ?? 0) - clip.bounds.width)
        guard maxX > 0 else { return false }

        let factor: CGFloat = precise ? 1 : 28
        let x = min(max(0, clip.bounds.origin.x - dy * factor), maxX)
        clip.scroll(to: NSPoint(x: x, y: clip.bounds.origin.y))
        scrollView.reflectScrolledClipView(clip)
        return true
    }

    private func horizontalBoardScrollView() -> NSScrollView? {
        guard let root = boardPanel.contentView else { return nil }
        return firstOverflowingScrollView(in: root)
    }

    private func firstOverflowingScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView,
           let document = scrollView.documentView,
           document.frame.width > scrollView.contentView.bounds.width + 1 {
            return scrollView
        }
        for subview in view.subviews {
            if let found = firstOverflowingScrollView(in: subview) {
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
                onClearHistory: { [weak self] in self?.store.clearAll() }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 500, height: 640),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Mone 设置"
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

        let target = previousApp
        previousApp = nil
        hideBoard()
        guard let target else { return }

        // 等面板收起后把焦点还给原应用，再模拟 ⌘V 粘贴到原光标处。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            target.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                self?.postPasteShortcut()
            }
        }
    }

    private func postPasteShortcut() {
        guard AXIsProcessTrusted() else {
            guard !didPromptAccessibility else { return }
            didPromptAccessibility = true
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            return
        }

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

        let alert = NSAlert()
        alert.messageText = "新建分类"
        alert.informativeText = "输入分类名称后，可把剪贴板卡片移动到该分类。"
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "分类名称，例如 git"
        alert.accessoryView = field

        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn,
              let category = categoryStore.add(name: field.stringValue) else {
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
