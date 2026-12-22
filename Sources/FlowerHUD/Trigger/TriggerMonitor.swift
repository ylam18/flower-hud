import AppKit
import CoreGraphics

/// Both tap sources run on the main loop. Idle input never includes pointer motion.
final class TriggerMonitor {
    struct Tap {
        let enable: (Bool) -> Void
        let isEnabled: () -> Bool
        let remove: () -> Void

        static func install(mask: CGEventMask, enabled: Bool, owner: UnsafeMutableRawPointer) -> Tap? {
            guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                               options: .defaultTap, eventsOfInterest: mask,
                                               callback: triggerTapCallback, userInfo: owner) else { return nil }
            // CG creates taps enabled. Disable the movement tap before attaching its source.
            CGEvent.tapEnable(tap: port, enable: enabled)
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            return Tap(enable: { CGEvent.tapEnable(tap: port, enable: $0) },
                       isEnabled: { CGEvent.tapIsEnabled(tap: port) }, remove: {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
                CFMachPortInvalidate(port)
            })
        }
    }

    var trigger: Trigger {
        didSet { if trigger != oldValue { cancel() } }
    }
    var onPress: ((CGPoint) -> Void)?
    var onMove: ((CGPoint) -> Void)?
    var onRelease: ((CGPoint) -> Void)?
    var onCancel: (() -> Void)?

    private var buttons: Tap?
    private var motion: Tap?
    private var pressedAt: CGEventTimestamp?
    // A consumed press owns its repeats and release even after a cancellation or rebind.
    private enum Press: Hashable { case key(Int64), button(Int64) }
    private var consumed = Set<Press>()
    private var desktopTop: CGFloat = 0

    init(trigger: Trigger) {
        self.trigger = trigger
    }

    @discardableResult
    func start(install: (CGEventMask, Bool, UnsafeMutableRawPointer) -> Tap? = Tap.install) -> Bool {
        guard buttons == nil else { return true }
        func mask(_ types: [CGEventType]) -> CGEventMask {
            types.reduce(0) { $0 | (1 << $1.rawValue) }
        }
        let keysAndButtons = mask([.keyDown, .keyUp, .leftMouseDown, .leftMouseUp,
                                   .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp])
        let movement = mask([.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged])
        let owner = Unmanaged.passUnretained(self).toOpaque()
        guard let buttons = install(keysAndButtons, true, owner) else { return false }
        guard let motion = install(movement, false, owner) else {
            buttons.remove()
            return false
        }
        self.buttons = buttons
        self.motion = motion
        return true
    }

    func stop() {
        cancel()
        consumed.removeAll()
        motion?.remove()
        buttons?.remove()
        motion = nil
        buttons = nil
    }

    private func cancel() {
        guard pressedAt != nil else { return }
        pressedAt = nil
        motion?.enable(false)
        onCancel?()
    }

    /// Only a matched press, its repeats and its release are consumed.
    func handle(type: CGEventType, event: CGEvent) -> Bool {
        guard let buttons else { return false }
        // Quartz points are measured downwards from the top of the primary display,
        // even on a secondary screen above it or to its left.
        func point() -> CGPoint {
            let p = event.location
            return CGPoint(x: p.x, y: desktopTop - p.y)
        }

        // A disable report can arrive after the release or even after a reopen.
        // Check the actual ports before committing, as well as on notification.
        func recoverIfInterrupted() -> Bool {
            let lostButtons = !buttons.isEnabled()
            let lostMotion = pressedAt != nil && motion?.isEnabled() == false
            guard lostButtons || lostMotion else { return false }
            cancel()
            if lostButtons { buttons.enable(true) }
            return true
        }

        let down: Bool
        let input: Press
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            _ = recoverIfInterrupted()
            return false
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if let pressedAt, event.timestamp >= pressedAt { onMove?(point()) }
            return false
        case .keyDown, .keyUp:
            input = .key(event.getIntegerValueField(.keyboardEventKeycode))
            down = type == .keyDown
            if down && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
                return consumed.contains(input)
            }
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            input = .button(event.getIntegerValueField(.mouseEventButtonNumber))
            down = type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
        default:
            return false
        }

        let modifiers: UInt64?
        switch (trigger, input) {
        case (.keyboard(let code, let flags), .key(let key)) where key == Int64(code):
            modifiers = flags
        case (.mouse(let number), .button(let button)) where button == number:
            modifiers = nil
        default:
            let owned = consumed.remove(input) != nil
            return !down && owned
        }
        if let pressedAt, event.timestamp < pressedAt { return false }
        if down {
            if let modifiers, event.flags.rawValue & Trigger.modifierMask != modifiers & Trigger.modifierMask {
                consumed.remove(input)
                cancel()
                return false
            }
            consumed.insert(input)
            // A fresh physical down can follow a lost up. End that hold without selecting.
            if pressedAt != nil { onCancel?() }
            desktopTop = NSScreen.screens.first?.frame.maxY ?? CGDisplayBounds(CGMainDisplayID()).height
            pressedAt = event.timestamp
            motion?.enable(true)
            onPress?(point())
        } else {
            guard consumed.remove(input) != nil else { return false }
            guard pressedAt != nil else { return true }
            if recoverIfInterrupted() { return true }
            pressedAt = nil
            motion?.enable(false)
            onRelease?(point())
        }
        return true
    }

    deinit { stop() }
}

private func triggerTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<TriggerMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    return monitor.handle(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
}
