import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// 面板保持 nonactivating 时，用 CGEvent tap 拦截 ← → ↩ Tab（与自动粘贴一样需要辅助功能权限）。
final class BoardNavigationTap: @unchecked Sendable {
    var onLeft: (() -> Void)?
    var onRight: (() -> Void)?
    var onReturn: (() -> Void)?
    /// `true` = Tab 下一个标签，`false` = Shift+Tab 上一个。
    var onTab: ((Bool) -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let lock = NSLock()
    private var enabled = false

    @discardableResult
    func start() -> Bool {
        stop()

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let refcon {
                    let owner = Unmanaged<BoardNavigationTap>.fromOpaque(refcon).takeUnretainedValue()
                    if let port = owner.tap {
                        CGEvent.tapEnable(tap: port, enable: true)
                    }
                }
                return Unmanaged.passUnretained(event)
            }
            guard type == .keyDown, let refcon else {
                return Unmanaged.passUnretained(event)
            }

            let owner = Unmanaged<BoardNavigationTap>.fromOpaque(refcon).takeUnretainedValue()
            owner.lock.lock()
            let isEnabled = owner.enabled
            owner.lock.unlock()
            guard isEnabled else {
                return Unmanaged.passUnretained(event)
            }

            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let shift = event.flags.contains(.maskShift)
            let action: (() -> Void)?
            switch keyCode {
            case kVK_LeftArrow:
                action = owner.onLeft
            case kVK_RightArrow:
                action = owner.onRight
            case kVK_Return, kVK_ANSI_KeypadEnter:
                action = owner.onReturn
            case kVK_Tab:
                let forward = !shift
                action = { owner.onTab?(forward) }
            default:
                return Unmanaged.passUnretained(event)
            }

            if let action {
                DispatchQueue.main.async(execute: action)
            }
            return nil
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        setEnabled(true)
        return true
    }

    func setEnabled(_ enabled: Bool) {
        lock.lock()
        self.enabled = enabled
        lock.unlock()
    }

    func stop() {
        setEnabled(false)
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            self.source = nil
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            self.tap = nil
        }
    }

    deinit {
        stop()
    }
}
