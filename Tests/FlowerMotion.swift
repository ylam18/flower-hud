import AppKit
import SwiftUI
import ScreenCaptureKit
import Combine

// Optimized executable. Never use assert() for a test condition.
private func check(_ ok: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    if !ok() {
        fputs("FAIL FlowerMotion.swift:\(line) \(message)\n", stderr)
        exit(1)
    }
}

private var now: Double { ProcessInfo.processInfo.systemUptime }
private func drain(_ duration: Double) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: duration))
}
private func waitFor(_ description: String, timeout: Double = 2, _ ready: () -> Bool) {
    let end = now + timeout
    while !ready() && now < end { drain(0.001) }
    check(ready(), "timeout waiting for \(description)")
}
private func ms(_ seconds: Double) -> String { String(format: "%.3f ms", seconds * 1000) }

private final class Log {
    private let lock = NSLock()
    private var entries = [String]()
    func add(_ value: String) {
        lock.lock()
        entries.append(value)
        lock.unlock()
    }
    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

private func app(_ i: Int) -> AppItem {
    AppItem(url: URL(fileURLWithPath: "/Fixture/\(i).app"), name: "Studio \(i + 1)")
}
private let fixtures = (0..<8).map { PetalItem.app(app($0)) } + [
    PetalItem(name: "Tools", action: .systemAction(.missionControl), symbolName: "wrench.and.screwdriver.fill")
]
private let key = Trigger.keyboard(keyCode: 49, modifiers: CGEventFlags.maskCommand.rawValue)
private let top = NSScreen.screens.first!.frame.maxY
private let origin = CGPoint(x: NSScreen.screens.first!.frame.midX, y: NSScreen.screens.first!.frame.midY)
private func point(_ angle: Double, _ r: CGFloat, _ center: CGPoint = origin) -> CGPoint {
    CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
}
private func petal(_ i: Int, _ r: CGFloat = 100, _ center: CGPoint = origin) -> CGPoint {
    point(.pi / 2 - 2 * .pi * Double(i) / 9, r, center)
}
private func sub(_ i: Int, _ count: Int = 4, anchor: Int = 0, radius: CGFloat = 172) -> CGPoint {
    point(FlowerLayout.subAngle(for: i, count: count, base: FlowerLayout.angle(for: anchor, count: 9)), radius)
}

// Distinct, inert AX handles. No test reads or writes these through macOS.
private let application = AXUIElementCreateApplication(1_900_000)
private let handles = (0..<16).map { AXUIElementCreateApplication(pid_t(1_900_001 + $0)) }
private func number(_ element: AXUIElement) -> Int {
    if element === application { return -1 }
    return handles.firstIndex { $0 === element }!
}

private func mockAccess(_ count: Int = 3, log: Log = Log()) -> WindowEnumerator.Access {
    WindowEnumerator.Access(pid: { _ in
        check(!Thread.isMainThread, "app lookup blocked main")
        log.add("pid")
        return 1_900_000
    }, application: { _ in application }, timeout: { element, seconds in
        check(!Thread.isMainThread, "AX timeout on main")
        check(seconds > 0 && seconds <= 0.25, "invalid AX timeout")
        log.add("timeout \(number(element))")
        return .success
    }, read: { element, name in
        check(!Thread.isMainThread, "AX read on main")
        let id = number(element)
        check(log.all.contains("timeout \(id)"), "missing timeout before AX read on element \(id)")
        log.add("read \(id) \(name)")
        switch name {
        case kAXWindowsAttribute: return Array(handles.prefix(count)) as CFArray
        case kAXSubroleAttribute: return kAXStandardWindowSubrole as CFString
        case kAXTitleAttribute: return "Design \(id + 1)" as CFString
        default: check(false, "unexpected AX read or minimized filter"); return nil
        }
    }, activate: { _ in check(false, "unexpected activation") },
       write: { _, _, _ in check(false, "unexpected AX write") },
       perform: { _, _ in check(false, "unexpected AX action") })
}

private func bitmap(_ w: Int, _ h: Int, variant: Int = 0) -> CGImage {
    let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(w) / 380, y: CGFloat(h) / 240)
    func block(_ rect: CGRect, _ color: UInt32, _ radius: CGFloat = 0) {
        context.setFillColor(red: CGFloat(color >> 16) / 255, green: CGFloat((color >> 8) & 255) / 255,
                             blue: CGFloat(color & 255) / 255, alpha: 1)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
    }
    block(CGRect(x: 0, y: 0, width: 380, height: 240), 0xFAF9F6)
    block(CGRect(x: 0, y: 215, width: 380, height: 25), 0xECEBE8)
    for (i, c) in [0xF07665, 0xF2BF60, 0x5BC395].enumerated() {
        block(CGRect(x: 12 + 13 * i, y: 224, width: 7, height: 7), UInt32(c), 3.5)
    }
    block(CGRect(x: 16, y: 182, width: 110, height: 12), 0x272841, 4)
    block(CGRect(x: 16, y: 166, width: 174, height: 6), 0xB6B6C1, 3)
    let colors: [UInt32] = [0x5552AD, 0xED975E, 0x178F87, 0xD6667F]
    for i in 0..<3 {
        let x = 16 + i * 119
        block(CGRect(x: x, y: 56, width: 110, height: 96), colors[(i + variant) % 4], 8)
        block(CGRect(x: x + 28, y: 77, width: 54, height: 54), 0xFFF0CC, CGFloat(i * 13))
        block(CGRect(x: x, y: 34, width: 79, height: 7), 0x323350, 3)
        block(CGRect(x: x, y: 21, width: 47, height: 5), 0xB3B4BC, 2)
    }
    return context.makeImage()!
}

private func mockSource(_ log: Log = Log()) -> WindowCapture.Source {
    WindowCapture.Source(permitted: {
        check(!Thread.isMainThread, "permission check on main"); log.add("permission"); return true
    }, request: { log.add("prompt"); return false }, windowID: {
        check(!Thread.isMainThread, "window lookup on main")
        let id = number($0) + 1
        log.add("id \(id)")
        return CGWindowID(id)
    }, surface: { id in
        check(!Thread.isMainThread, "shareable windows on main")
        return .init(points: CGSize(width: 1140, height: 720), scale: 2) { config in
            check(!Thread.isMainThread, "capture on main")
            log.add("raw \(id)")
            return bitmap(config.width, config.height, variant: Int(id))
        }
    }, legacy: { _ in check(false, "unexpected legacy capture"); return nil })
}

private final class Taps {
    var enabled = [CGEventMask: Bool]()
    var changes = [String]()
    var selfDisable: (() -> Void)?
    var disableReports = 0
    let buttons = mask([.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                        .otherMouseDown, .otherMouseUp, .keyDown, .keyUp])
    let motion = mask([.leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .mouseMoved])

    func install(_ mask: CGEventMask, _ initial: Bool, _ context: UnsafeMutableRawPointer) -> TriggerMonitor.Tap? {
        check(mask == buttons || mask == motion, "incorrect registration mask \(mask) for trigger or held motion")
        check(enabled[mask] == nil && initial == (mask == buttons), "wrong initial enabled state")
        func set(_ on: Bool) {
            check(mask != buttons || on, "lost trigger delivery")
            if !on, enabled[mask] == true {
                DispatchQueue.main.async { [weak self] in
                    self?.disableReports += 1
                    self?.selfDisable?()
                }
            }
            changes.append("\(mask)=\(on)")
            enabled[mask] = on
        }
        set(initial)
        return TriggerMonitor.Tap(enable: set, isEnabled: { self.enabled[mask] == true }, remove: {
            self.enabled[mask] = nil
            self.changes.append("removed \(mask)")
        })
    }
    func verify(_ held: Bool, line: Int = #line) {
        check(enabled == [buttons: true, motion: held], "tap enabled state for held=\(held)", line: line)
    }
}

private func mask(_ types: [CGEventType]) -> CGEventMask {
    types.reduce(0) { $0 | (1 << $1.rawValue) }
}

private final class Rig {
    let monitor = TriggerMonitor(trigger: .default)
    let taps = Taps()
    let controller: FlowerController
    var model: FlowerModel { controller.model }
    var items = fixtures
    var theme: FlowerTheme = .iris
    var actions = [PetalItem]()
    var moves = 0, presses = 0, cancels = 0
    private let draw: (UUID, UUID?) -> Void

    init(access: WindowEnumerator.Access = mockAccess(), source: WindowCapture.Source = mockSource(),
         icons: PetalIcons = PetalIcons(version: { _ in nil }, lookup: { _ in NSImage(size: .init(width: 36, height: 36)) }),
         native: Bool = false) {
        weak var rig: Rig?
        controller = FlowerController(itemsProvider: { rig!.items }, themeProvider: { rig!.theme },
                                      icons: icons, access: access, source: source)
        draw = controller.model.onDraw!
        rig = self
        if !native { model.onDraw = nil }
        controller.onSelect = { [weak self] item in
            check(Thread.isMainThread, "action off main")
            self?.actions.append(item)
        }
        monitor.onPress = { [weak self] p in self?.presses += 1; self?.controller.show(at: p) }
        monitor.onMove = { [weak self] p in self?.moves += 1; self?.controller.move(to: p) }
        monitor.onRelease = { [weak self] p in self?.controller.hideAndSelect(at: p) }
        monitor.onCancel = { [weak self] in self?.cancels += 1; self?.controller.cancel() }
        taps.selfDisable = { [weak self] in self?.send(.tapDisabledByUserInput, delayedReport: true) }
        check(monitor.start(install: taps.install), "tap install failed")
        taps.verify(false)
    }

    @discardableResult
    func send(_ type: CGEventType, _ p: CGPoint = origin, button: Int64 = 3, code: Int64 = 49,
              flags: CGEventFlags = .maskCommand, repeatKey: Bool = false, stamp: UInt64? = nil,
              motionTap: Bool = false, delayedReport: Bool = false) -> Bool {
        if !delayedReport && (type == .tapDisabledByTimeout || type == .tapDisabledByUserInput) {
            taps.enabled[motionTap ? taps.motion : taps.buttons] = false
        }
        let event = CGEvent(source: nil)!
        event.type = type
        event.location = CGPoint(x: p.x, y: top - p.y)
        event.timestamp = stamp ?? DispatchTime.now().uptimeNanoseconds
        if type == .keyDown || type == .keyUp {
            event.setIntegerValueField(.keyboardEventKeycode, value: code)
            event.setIntegerValueField(.keyboardEventAutorepeat, value: repeatKey ? 1 : 0)
            event.flags = flags
        } else {
            event.setIntegerValueField(.mouseEventButtonNumber, value: button)
        }
        return monitor.handle(type: type, event: event)
    }

    func press(_ center: CGPoint = origin) {
        check(send(.otherMouseDown, center), "press was not consumed")
        taps.verify(true)
    }
    func release(_ target: CGPoint) {
        check(send(.otherMouseUp, target), "matched release was not consumed")
        taps.verify(false)
    }
    func move(_ p: CGPoint) {
        check(!send(.otherMouseDragged, p), "drag should pass through")
    }
    func pendingDraw() -> () -> Void {
        let session = model.session, fan = model.subItems.first!.id
        return { [draw] in draw(session, fan) }
    }
    func expand(_ index: Int = 0) {
        move(petal(index, 175))
        waitFor("fan \(index)") { self.model.expandedIndex == index }
        pendingDraw()()
    }
    deinit { monitor.stop() }
}


private func selection() {
    let reads = Log(), captures = Log()
    let r = Rig(access: mockAccess(log: reads), source: mockSource(captures))
    var stable = 0, changed = 0, center = 0
    for from in 0..<9 {
        for to in 0..<9 {
            let start = r.actions.count
            r.press()
            r.move(petal(from))
            check(r.model.highlightedIndex == from, "move did not publish \(from)")
            r.release(petal(to))
            check(r.actions.count == start + 1 && r.actions.last == fixtures[to], "final direction \(from) -> \(to)")
            if from == to { stable += 1 } else { changed += 1 }
        }
        let before = r.actions.count
        r.press()
        r.move(petal(from))
        r.release(origin)
        check(r.actions.count == before, "return to center selected \(from)")
        center += 1
    }
    check(reads.all.isEmpty && captures.all.isEmpty, "release started discovery or capture")
    print("Matrix: \(changed) changed, \(stable) stable, \(center) center cancellations")

    let motions: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
    for center in [CGPoint(x: -2200, y: -340), CGPoint(x: -800, y: top + 1100), CGPoint(x: 4100, y: 545)] {
        r.press(center)
        for (i, type) in motions.enumerated() {
            check(!r.send(type, petal(i, 95, center)), "movement consumed")
            check(r.model.highlightedIndex == i, "motion or display conversion failed")
        }
        r.release(petal(6, 190, center))
        check(r.actions.last == fixtures[6], "release on offset display")
    }
    for a in [Double.pi - 0.0001, -Double.pi + 0.0001] {
        r.press()
        r.release(point(a, 100))
        check(r.actions.last == fixtures[7], "angle wrap")
    }
    r.press()
    r.move(petal(8, 220))
    let count = r.actions.count
    var publications = 0
    let observation = r.model.objectWillChange.sink { publications += 1 }
    for _ in 0..<1000 { r.move(petal(8, 200)) }
    check(publications == 0, "stationary highlight republished \(publications) times")
    observation.cancel()
    r.release(petal(0, 41.99))
    check(r.actions.count == count && reads.all.isEmpty, "deadzone or command expansion")
    r.press()
    r.release(petal(0, 42))
    check(r.actions.last == fixtures[0], "42pt boundary")
    r.press()
    r.move(petal(0, 137.99))
    drain(0.03)
    check(reads.all.isEmpty, "expansion before 138")
    r.move(petal(0, 138))
    waitFor("138pt expansion") { r.model.expandedIndex == 0 }
    let stale = r.pendingDraw()
    check(captures.all.isEmpty, "preview before fan draw")
    r.release(sub(3))
    check(r.actions.last == fixtures[1], "undrawn fan stole release")
    r.press()
    r.move(petal(0, 155))
    waitFor("new fan") { r.model.expandedIndex == 0 }
    stale()
    r.release(sub(0))
    check(r.actions.last == fixtures[8], "old draw acknowledged new fan")

    r.press()
    r.expand()
    let sameHold = r.pendingDraw()
    r.move(petal(0, 100))
    r.move(petal(0, 166))
    waitFor("replacement fan") { r.model.expandedIndex == 0 }
    sameHold()
    r.release(sub(0))
    check(r.actions.last == fixtures[8], "old fan acknowledged replacement in the same hold")
    r.press()
    r.expand()
    r.move(petal(0, 118))
    check(r.model.expandedIndex == 0 && r.model.subHighlightedIndex != nil, "collapsed at 118")
    r.move(petal(0, 117.99))
    check(r.model.expandedIndex == nil, "failed to collapse below 118")
    r.expand()
    let expected = r.model.subItems[2]
    r.release(sub(2))
    check(r.actions.last == expected, "drawn fan ignored release angle")
    r.press()
    r.expand()
    r.release(sub(3))
    check(r.actions.last?.name == "New Window", "New Window release")
    r.press()
    r.expand()
    r.release(petal(5, 100))
    check(r.actions.last == fixtures[5], "release inside fan collapse threshold")
    r.press()
    r.expand()
    let previous = r.actions.count
    r.release(origin)
    check(r.actions.count == previous, "fan release in center")
    for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
        r.press()
        r.send(type)
        r.taps.verify(false)
    }
    r.press()
    r.monitor.trigger = key
    r.taps.verify(false)
    check(r.send(.keyDown), "key down")
    r.taps.verify(true)
    check(r.send(.keyUp, petal(2), flags: []), "modifier-first release")
    check(r.actions.last == fixtures[2], "keyboard final coordinates")
    r.taps.verify(false)
    let moves = r.moves
    for type in motions { r.send(type) }
    check(r.moves == moves, "idle movement delivered")
    r.send(.keyDown)
    r.monitor.stop()
    check(r.taps.enabled.isEmpty && !r.send(.keyUp), "stop left a live tap")
    print("PASS selection, button mask \(r.taps.buttons), motion mask \(r.taps.motion), \(r.taps.changes.count) transitions, 1000 unchanged moves with zero publications, 42/118/138, wrap, displays, fan draw and stale draw")
}

private func interruptedReleases() {
    let r = Rig()
    for keyboard in [false, true] {
        r.monitor.trigger = keyboard ? key : .default
        let down: CGEventType = keyboard ? .keyDown : .otherMouseDown
        let up: CGEventType = keyboard ? .keyUp : .otherMouseUp
        for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            for port in [r.taps.motion, r.taps.buttons] {
                for delayed in [false, true] {
                    let actions = r.actions.count, cancels = r.cancels
                    check(r.send(down), "interruption test press")
                    r.move(petal(3))
                    r.taps.enabled[port] = false
                    if !delayed { r.send(type, delayedReport: true) }
                    check(r.send(up, petal(3)) && !r.send(up), "lost release not consumed exactly once")
                    check(r.actions.count == actions && r.cancels == cancels + 1, "lost tap dispatched before report")
                    r.taps.verify(false)
                    check(r.send(down), "failed immediate reopen")
                    if delayed { r.send(type, delayedReport: true) }
                    r.taps.verify(true)
                    check(r.send(up, petal(6)) && r.actions.count == actions + 1 && r.actions.last == fixtures[6],
                          "old interruption changed fresh action")
                }
            }
        }
    }
    print("PASS interrupted releases, both tap sources, disable reasons, trigger types and notification orders")
}

private func orderedFocus() {
    let steps = ["timeout", kAXMinimizedAttribute, kAXMainAttribute, kAXRaiseAction]
    for (index, stall) in steps.enumerated() {
        let r = Rig(), log = Log()
        let resume = DispatchSemaphore(value: 0)
        func step(_ element: AXUIElement, _ name: String) {
            check(!Thread.isMainThread, "ordered focus on main")
            let id = number(element)
            if id == 0 && name == stall {
                log.add("blocked")
                check(resume.wait(timeout: .now() + 2) == .success, "focus blocked newer selection")
            }
            log.add("\(id) \(name)")
        }
        var access = mockAccess()
        access.activate = { _ in check(Thread.isMainThread, "focus activation off main"); log.add("activated") }
        access.timeout = { element, _ in step(element, "timeout"); return .success }
        access.write = { element, name, _ in step(element, name) }
        access.perform = step
        r.controller.onSelect = { item in
            guard case .focusWindow(let ref) = item.action else { check(false, "expected a window"); return }
            WindowEnumerator.focus(window: ref.element, pid: ref.pid, access: access)
        }
        func select(_ window: Int) {
            r.press()
            r.expand()
            r.release(sub(window))
        }
        select(0)
        waitFor("first stalled focus") { log.all.contains("blocked") }
        select(1)
        let latest = stall == kAXMainAttribute ? 2 : 1
        if latest == 2 { select(2) }
        drain(0.01)
        check(log.all.filter { $0 == "activated" }.count == latest + 1, "activation delayed or retried")
        check(log.all.last == "activated", "overlapping focus writes")
        resume.signal()
        waitFor("last raise") { log.all.contains("\(latest) \(kAXRaiseAction)") }
        let effects = log.all.filter { $0 != "activated" && $0 != "blocked" }
        let expected = steps.prefix(index + 1).map { "0 \($0)" } + steps.map { "\(latest) \($0)" }
        check(effects == expected, "obsolete focus effects after \(stall): \(effects)")
    }
    print("PASS ordered focus, superseded timeout, restore, main and raise, only latest queued target applied")
}

private func lifetime() {
    let r = Rig()
    r.monitor.trigger = key
    check(!r.send(.keyDown, flags: []) && !r.send(.keyUp) && !r.send(.keyDown, code: 15), "unrelated keyboard")
    check(!r.send(.keyDown, repeatKey: true) && r.presses == 0, "orphan repeat began hold")
    check(r.send(.keyDown) && r.send(.keyDown, repeatKey: true), "held repeat")
    check(!r.send(.otherMouseDown) && !r.send(.keyUp, code: 15), "unrelated input captured")
    check(r.presses == 1 && r.actions.isEmpty, "early dispatch")
    check(r.send(.keyUp, petal(4), flags: []) && !r.send(.keyUp, petal(3)), "release ownership")
    check(r.actions == [fixtures[4]], "duplicate or missing action")
    for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
        let presses = r.presses, cancels = r.cancels
        r.send(.keyDown)
        r.move(petal(7))
        r.send(type)
        r.send(type)
        r.taps.verify(false)
        check(r.send(.keyDown, flags: [], repeatKey: true), "interrupted key repeat leaked to foreground")
        drain(0.003)
        check(r.send(.keyUp, petal(7)) && !r.send(.keyUp), "interrupted key-up leaked or remained owned")
        check(!r.send(.keyDown, repeatKey: true), "orphan repeat swallowed after key-up")
        check(r.presses == presses + 1 && r.cancels == cancels + 1 && r.actions.count == 1,
              "interrupted gesture repeated or dispatched")
        r.send(.keyDown)
        r.send(type, motionTap: true)
        r.taps.verify(false)
        check(r.cancels == cancels + 2, "real motion tap interruption ignored")
        r.send(.keyDown)
        r.taps.verify(true)
        r.send(.keyUp)
        r.taps.verify(false)
    }
    let beforeKey = r.presses
    r.send(.keyDown)
    r.move(petal(6))
    let beforeRestart = r.taps.changes.count
    r.send(.keyDown)
    check(!r.taps.changes.dropFirst(beforeRestart).contains("\(r.taps.motion)=false"), "motion disabled during lost-up recovery")
    drain(0.005)
    r.taps.verify(true)
    r.send(.keyUp, petal(2))
    check(r.presses == beforeKey + 2 && r.actions == [fixtures[4], fixtures[2]], "missed key up prevented next gesture")

    r.monitor.trigger = .default
    check(!r.send(.leftMouseDown, button: 0), "unrelated button consumed")
    for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
        for motion in [false, true] {
            r.press()
            r.move(petal(8))
            r.send(type, motionTap: motion)
            r.taps.verify(false)
            check(r.send(.otherMouseUp, petal(8)) && !r.send(.otherMouseUp),
                  "interrupted mouse-up leaked or remained owned")
        }
    }
    r.press()
    r.monitor.trigger = key
    check(r.send(.keyDown) && r.send(.otherMouseUp) && !r.send(.otherMouseUp), "rebound mouse-up leaked")
    r.taps.verify(true)
    check(r.send(.keyUp) && r.actions.count == 2, "interrupted mouse triggered an action")
    r.monitor.trigger = .default
    r.press()
    r.monitor.trigger = key
    check(!r.send(.otherMouseDown) && !r.send(.otherMouseUp), "fresh unbound press inherited ownership")
    r.monitor.trigger = .default
    r.press()
    r.monitor.stop()
    check(r.monitor.start(install: r.taps.install) && !r.send(.otherMouseUp), "stop retained mouse ownership")
    let beforeMouse = r.presses
    r.press()
    r.move(petal(8))
    r.press()
    check(r.presses == beforeMouse + 2, "lost mouse up prevented next gesture")
    check(!r.send(.otherMouseUp, petal(8), stamp: 1), "late up ended a new hold")
    r.release(petal(1))
    check(r.actions.last == fixtures[1] && r.actions.count == 3, "lost mouse up recovery")
    for (button, down, up) in [(0, CGEventType.leftMouseDown, CGEventType.leftMouseUp),
                               (1, .rightMouseDown, .rightMouseUp)] {
        r.monitor.trigger = .mouse(button: button)
        check(r.send(down, button: Int64(button)) && r.send(up, petal(button), button: Int64(button)), "mouse binding")
        check(r.actions.last == fixtures[button], "button action")
    }
    r.monitor.trigger = .default
    r.items = []
    r.press()
    r.release(petal(2))
    r.controller.hideAndSelect(at: petal(2))
    drain(0.19)
    check(r.actions.count == 5 && !r.controller.panel.isVisible && !r.model.visible, "empty source or late open")
    r.items = fixtures
    let reports = r.taps.disableReports
    for _ in 0..<100 {
        r.press()
        r.release(petal(1))
    }
    r.press()
    drain(0.24)
    check(r.taps.disableReports == reports + 100, "missing delayed self-disable reports")
    r.taps.verify(true)
    check(r.actions.count == 105 && r.controller.panel.isVisible && r.model.visible, "stale dismissal hid reopened panel")
    r.send(.tapDisabledByTimeout)
    check(!r.model.visible, "failed cancellation")

    let log = Log()
    var access = mockAccess()
    access.activate = { _ in check(Thread.isMainThread, "activation off main"); log.add("activate") }
    access.timeout = { element, interval in
        check(!Thread.isMainThread, "blocking focus on main")
        check(element === handles[0] && interval > 0 && interval <= 0.25, "focus timeout on wrong element")
        log.add("timeout")
        return .success
    }
    access.write = { element, name, value in
        check(!Thread.isMainThread && element === handles[0], "focus AX write thread/target")
        log.add("\(name) \(value)")
        if name == kAXMinimizedAttribute { Thread.sleep(forTimeInterval: 0.25) }
    }
    access.perform = { element, action in
        check(!Thread.isMainThread && element === handles[0], "focus action thread/target")
        log.add(action)
    }
    let f = Rig()
    f.controller.onSelect = { item in
        guard case .focusWindow(let ref) = item.action else { check(false, "expected focus"); return }
        WindowEnumerator.focus(window: ref.element, pid: ref.pid, access: access)
    }
    f.press()
    f.expand()
    let start = now
    f.release(sub(0))
    let returned = now - start
    check(!f.model.visible, "dismissal did not start before focus")
    f.press()
    waitFor("next press while focus stalls") { f.model.visible && log.all.count >= 3 }
    let reopened = now - start
    check(!log.all.contains(kAXRaiseAction), "focus blocked next press")
    waitFor("focus complete") { log.all.contains(kAXRaiseAction) }
    check(log.all == ["activate", "timeout", "AXMinimized false", "AXMain true", "AXRaise"], "focus sequence \(log.all)")
    f.release(origin)
    interruptedReleases()
    orderedFocus()
    print("PASS lifetime, modified keys, interrupted repeats, key and mouse up consumed once, rebind and stop, both taps recover, 100 delayed self-disable reports across 100 reopens, empty preset, focus returned \(ms(returned)), reopened \(ms(reopened)) before 250 ms stalled focus finished once")
}

@main
private struct FlowerMotion {
    @MainActor
    static func main() throws {
        let host = NSApplication.shared
        host.setActivationPolicy(.accessory)
        host.finishLaunching()
        switch CommandLine.arguments[1] {
        case "selection": selection()
        case "lifetime": lifetime()
        case "discovery": discovery()
        case "previews": previews()
        case "icons": icons()
        case "bench": bench()
        case "smoke": try smoke()
        default: check(false, "unknown mode")
        }
    }
}

private func discovery() {
    for count in [0, 1, 7, 10] {
        let log = Log()
        let r = Rig(access: mockAccess(count, log: log))
        r.press()
        r.move(petal(0, 170))
        waitFor("stationary fan") { r.model.expandedIndex == 0 }
        let n = min(7, count)
        check(r.model.subItems.map(\.name) == (0..<n).map { "Design \($0 + 1)" } + ["New Window"],
              "window cap, order or New Window")
        check(r.model.subHighlightedIndex != nil, "stationary pointer never resolved")
        check(log.all.filter { $0.hasPrefix("read") }.count == 1 + 2 * n, "read beyond seventh eligible window")
        r.release(origin)
    }

    let timedLog = Log()
    var timed = mockAccess(4, log: timedLog)
    let rawRead = timed.read
    timed.read = { element, key in
        if element === handles[0] && key == kAXSubroleAttribute { Thread.sleep(forTimeInterval: 0.26) }
        return rawRead(element, key)
    }
    let timedRig = Rig(access: timed)
    timedRig.press()
    timedRig.expand()
    check(timedRig.model.subItems.count == 1 && !timedLog.all.contains("timeout 1"),
          "discovery exceeded overall deadline")
    timedRig.release(origin)

    let log = Log()
    var mixed = mockAccess(12, log: log)
    let read = mixed.read, timeout = mixed.timeout
    mixed.timeout = { element, seconds in
        if element === handles[0] { return .invalidUIElement }
        return timeout(element, seconds)
    }
    mixed.read = { element, name in
        let result = read(element, name)
        if element === handles[1], name == kAXSubroleAttribute { return "AXDialog" as CFString }
        if element === handles[2], name == kAXTitleAttribute { return nil }
        return result
    }
    let partial = Rig(access: mixed)
    partial.press()
    partial.expand()
    check(partial.model.subItems.map(\.name) == [app(0).name] + (4...9).map { "Design \($0)" } + ["New Window"],
          "skipped entries occupied slots or untitled window lost")
    check(!log.all.contains("timeout 9"), "visited window after eligible seven")
    partial.release(origin)
    var failed = mockAccess()
    failed.timeout = { _, _ in .invalidUIElement }
    failed.read = { _, _ in check(false, "read without timeout"); return nil }
    let empty = Rig(access: failed)
    empty.press()
    empty.expand()
    check(empty.model.subItems.map(\.name) == ["New Window"], "failed AX app should still allow New Window")
    empty.release(origin)

    let events = Log()
    var slow = mockAccess()
    slow.pid = { item in
        check(!Thread.isMainThread, "stalled discovery on main")
        events.add("start \(item.name)")
        if item == app(0) {
            Thread.sleep(forTimeInterval: 0.25)
            events.add("late")
        }
        return 1_900_000
    }
    let r = Rig(access: slow)
    r.press()
    r.move(petal(0, 170))
    waitFor("stalled app") { !events.all.isEmpty }
    let start = now
    DispatchQueue.main.async {
        r.move(petal(1))
        check(r.model.highlightedIndex == 1, "pending target locked direction")
        r.move(origin)
        check(r.model.highlightedIndex == nil, "center did not clear pending work")
        r.move(petal(0, 172))
        r.release(petal(2, 172))
        r.press()
        r.move(petal(1, 170))
    }
    waitFor("responsive app") { r.model.expandedIndex == 1 }
    let elapsed = now - start
    check(!events.all.contains("late") && r.actions == [fixtures[2]], "slow target blocked later gesture or release")
    drain(0.29)
    check(events.all.contains("late") && r.model.expandedIndex == 1 && r.actions.count == 1, "old result replaced new fan")
    r.move(petal(2, 170))
    waitFor("switch before draw") { r.model.expandedIndex == 2 }
    r.move(petal(4, 90))
    check(r.model.expandedIndex == nil && r.model.highlightedIndex == 4, "reversal before draw")
    r.release(origin)

    let starts = Log()
    let gate = DispatchSemaphore(value: 0)
    var busy = mockAccess()
    busy.pid = { item in
        starts.add(item.name)
        if item != app(3) { _ = gate.wait(timeout: .now() + 2) }
        return 1_900_000
    }
    let stress = Rig(access: busy)
    stress.press()
    stress.move(petal(0, 170))
    waitFor("first blocked lookup") { starts.all.count == 1 }
    stress.move(petal(1, 170))
    waitFor("second blocked lookup") { starts.all.count == 2 }
    for i in 0..<1000 { stress.move(petal(i % 2, 170)) }
    stress.move(petal(3, 170))
    drain(0.01)
    check(starts.all.count == 2, "unbounded concurrent discovery")
    gate.signal()
    gate.signal()
    waitFor("latest discovery") { stress.model.expandedIndex == 3 }
    check(starts.all == [app(0).name, app(1).name, app(3).name], "queued obsolete work")
    stress.release(petal(3, 170))
    check(stress.actions == [fixtures[3]], "not drawn should launch app")
    print("PASS discovery: 0/1/7/10, timeouts per element, partial data and early stop; switch and release \(ms(elapsed)) before 250 ms late completion, 1000 turns -> 2 active + latest")
}

private func sizeTests() {
    for legacy in [false, true] {
        for scale: CGFloat in [1, 2] {
            for (w, h, expectedW, expectedH) in [(2400, 1200, 380, 190), (900, 1800, 130, 260), (100, 80, 100, 80)] {
                let factor = min(Int(scale), w == 100 ? 1 : 2)
                let x = expectedW * factor, y = expectedH * factor
                var source = mockSource()
                if legacy {
                    source.surface = nil
                    source.legacy = { _ in
                        check(!Thread.isMainThread, "legacy capture on main")
                        return bitmap(w, h)
                    }
                } else {
                    source.surface = { _ in
                        .init(points: CGSize(width: w, height: h), scale: 1) { config in
                            check(config.width == x && config.height == y && !config.showsCursor,
                                  "incorrect 14+ request \(config.width) x \(config.height), expected \(x) x \(y)")
                            return bitmap(config.width, config.height)
                        }
                    }
                }
                var done = false
                Task.detached { [source] in
                    let image = await WindowCapture.image(for: handles[0], scale: scale, source: source)
                    check(image?.pixels.width == x && image?.pixels.height == y, "wrong retained thumbnail size")
                    check(image?.points == CGSize(width: expectedW, height: expectedH), "oversized preview points")
                    DispatchQueue.main.async { done = true }
                }
                waitFor("pixel sizing") { done }
                print("\(legacy ? "13 legacy" : "14+ request") \(w)x\(h) at \(Int(scale))x retained \(x)x\(y)")
            }
        }
    }
}

private func delayRawProvider(_ gate: DispatchSemaphore) {
    // Simulate a blocking, non-cooperative raw pixel provider.
    check(gate.wait(timeout: .now() + 3) == .success, "timed out waiting for synthetic raw pixels")
}

private func previews() {
    sizeTests()
    for failure in ["denied", "missing", "offscreen", "lookup", "cancelled", "pixels"] {
        let log = Log()
        var source = mockSource(log)
        source.reportFailure = { log.add("failure \($0.code)") }
        switch failure {
        case "denied":
            source.permitted = { log.add("permission"); return false }
        case "missing":
            source.windowID = { _ in log.add("missing"); return nil }
        case "offscreen":
            source.surface = { _ in log.add("offscreen"); return nil }
        case "lookup":
            source.surface = { _ in log.add("lookup"); throw CocoaError(.fileReadUnknown) }
        case "cancelled":
            source.surface = { _ in log.add("cancelled"); throw CancellationError() }
        default:
            source.surface = { _ in
                .init(points: CGSize(width: 100, height: 100), scale: 1) { _ in
                    log.add("pixels")
                    throw CocoaError(.fileReadUnknown)
                }
            }
        }
        let r = Rig(source: source)
        r.press()
        r.expand()
        let diagnosed = failure == "lookup" || failure == "pixels"
        let diagnostic = "failure \(CocoaError.fileReadUnknown.rawValue)"
        let signal = failure == "denied" ? "prompt" : failure
        waitFor("failure \(failure)") { log.all.contains(diagnosed ? diagnostic : signal) }
        for _ in 0..<40 { r.move(petal(0, 175)) }
        drain(0.01)
        check(log.all.filter { $0 == "permission" }.count == 1 && r.controller.previewModel.image == nil,
              "retried a failed stationary hover")
        if failure == "denied" { check(log.all == ["permission", "prompt"], "denied should request once and stop") }
        check(log.all.filter { $0.hasPrefix("failure ") }.count == (diagnosed ? 1 : 0), "wrong capture diagnostic for \(failure)")
        r.release(origin)
    }

    let events = Log()
    let gate = DispatchSemaphore(value: 0)
    var source = mockSource()
    source.surface = { id in
        .init(points: CGSize(width: 380, height: 240), scale: 1) { _ in
            events.add("start \(id)")
            if id == 1 {
                delayRawProvider(gate)
                events.add("late")
            }
            return bitmap(380, 240, variant: Int(id))
        }
    }
    let r = Rig(source: source)
    let preview = r.controller.previewModel
    r.press()
    r.expand()
    r.move(sub(0))
    waitFor("slow A") { events.all.contains("start 1") }
    r.move(sub(1))
    waitFor("fast B") { preview.image != nil }
    let b = preview.image
    gate.signal()
    waitFor("late A") { events.all.contains("late") }
    drain(0.02)
    check(preview.image === b, "stale A replaced B")
    r.move(sub(0))
    check(preview.image == nil && !r.controller.previewPanel.isVisible, "wrong panel visible during A")
    waitFor("second A") { events.all.filter { $0 == "start 1" }.count == 2 }
    r.move(sub(1))
    check(preview.image === b, "B not restored from cache")
    r.move(sub(3))
    check(preview.image == nil && !preview.visible, "New Window retained image")
    gate.signal()
    waitFor("second late A") { events.all.filter { $0 == "late" }.count == 2 }
    drain(0.02)
    check(preview.image == nil, "late capture after New Window")
    r.move(sub(1))
    check(events.all.filter { $0 == "start 2" }.count == 1, "redundant capture on revisit")
    r.move(petal(0, 80))
    check(!preview.visible && preview.image == nil, "collapse retained image")
    r.release(origin)

    for end in ["collapse", "cancel", "release"] {
        let before = events.all.count
        r.press()
        r.expand()
        r.move(sub(0))
        waitFor("capture before \(end)") { events.all.count > before }
        if end == "collapse" { r.move(origin) }
        if end == "cancel" { r.send(.tapDisabledByTimeout) }
        if end == "release" { r.release(sub(0)); r.press() }
        gate.signal()
        waitFor("old completion") { events.all.count > before + 1 }
        drain(0.02)
        check(preview.image == nil && !r.controller.previewPanel.isVisible, "late preview after \(end)")
        if end != "cancel" { r.release(origin) }
    }
    check(r.actions.count == 1, "completion dispatched action")

    let starts = Log()
    var blocked = mockSource()
    blocked.surface = { id in
        .init(points: CGSize(width: 170, height: 100), scale: 1) { _ in
            starts.add("start \(id)")
            if id != 3 { delayRawProvider(gate) }
            return bitmap(170, 100)
        }
    }
    let stress = Rig(source: blocked)
    stress.press()
    stress.expand()
    stress.move(sub(0))
    waitFor("first capture") { starts.all.count == 1 }
    stress.move(sub(1))
    waitFor("second capture") { starts.all.count == 2 }
    for i in 0..<1000 { stress.move(sub(i % 2)) }
    stress.move(sub(2))
    drain(0.015)
    check(starts.all.count == 2, "unbounded capture")
    gate.signal()
    gate.signal()
    waitFor("last preview") { stress.controller.previewModel.visible }
    check(starts.all == ["start 1", "start 2", "start 3"], "obsolete capture backlog")
    stress.release(origin)
    check(stress.controller.previewModel.image == nil, "last thumbnail escaped session")
    print("PASS previews, 12 pixel cases, denied/missing/offscreen, lookup and capture failure diagnostics, quiet cancellation, stationary failure, A/B/A, immediate clear, cache and late exits, 1000 hovers -> 2 active + latest")
}

private func prepared(_ icons: PetalIcons, _ items: [PetalItem]) -> [PetalIcon] {
    var result: [PetalIcon]?
    icons.prepare(items) { result = $0 }
    waitFor("icon batch") { result != nil }
    return result!
}

private func icons() {
    let log = Log()
    let versions = Log()
    let icons = PetalIcons(version: { path in
        check(!Thread.isMainThread, "icon file stat on main")
        guard !path.contains("absent") else { return nil }
        return .init(file: UInt64(versions.all.filter { $0 == path }.count), modified: nil)
    }, lookup: { path in
        check(!Thread.isMainThread, "icon lookup on input")
        log.add(path)
        return NSImage(size: NSSize(width: log.all.count + 12, height: 20))
    })
    let initial = prepared(icons, fixtures)
    check(log.all.count == 8 && initial[8] == .symbol("wrench.and.screwdriver.fill"), "override or lookup count")
    let dock = (0..<8).map { PetalItem.app(app($0)) } + [fixtures[8]]
    check(icons.icons(for: dock) == initial && prepared(icons, dock) == initial && log.all.count == 8, "fresh Dock IDs missed cache")
    let r = Rig(icons: icons)
    r.items = dock
    r.press()
    check(r.model.icons == initial, "warm first frame lacked prepared icons")
    r.move(petal(6))
    r.release(origin)
    r.press()
    drain(0.04)
    check(r.model.icons == initial && log.all.count == 8, "extra warm lookups")
    r.release(origin)
    versions.add(app(0).url.path)
    let replaced = prepared(icons, dock)
    check(replaced[0] != initial[0] && log.all.count == 9, "replacement at same path stayed stale")
    var changed = [fixtures[0], fixtures[1], fixtures[2], fixtures[3]]
    changed[0].action = .launchApp(app(12))
    changed[1].symbolName = "bolt"
    changed[2].action = .openPath(url: URL(fileURLWithPath: "/Fixture/absent"))
    changed[3].action = .openURL(url: URL(string: "about:blank")!, inApp: app(0))
    let updated = prepared(icons, changed)
    check(updated[0] != initial[0] && updated[1] == .symbol("bolt") && updated[3] == replaced[0], "preset changed source")
    check(log.all.count == 11 && log.all.contains("/Fixture/absent"), "missing file fallback bypassed")
    let many = (0..<(PetalIcons.capacity + 10)).map { PetalItem.app(app($0)) }
    _ = prepared(icons, many)
    let kept = icons.icons(for: many).filter { if case .image = $0 { return true }; return false }
    check(kept.count == PetalIcons.capacity, "unbounded icon cache")

    let gate = DispatchSemaphore(value: 0)
    let starts = Log()
    let delayed = PetalIcons(version: { _ in nil }, lookup: { path in
        starts.add(path)
        if path == app(0).url.path { delayRawProvider(gate) }
        return NSImage(size: NSSize(width: path == app(0).url.path ? 36 : 40, height: 40))
    })
    let s = Rig(icons: delayed)
    s.items = [fixtures[0]]
    s.press()
    waitFor("delayed previous icon") { starts.all.count == 1 }
    s.release(origin)
    s.items = [fixtures[1]]
    s.press()
    gate.signal()
    waitFor("new icon") {
        if case .image(let image) = s.model.icons[0] {
            check(image.size.width == 40, "old icon published into newer ring")
            return true
        }
        return false
    }
    s.release(origin)
    print("PASS icons, 8 cold lookups, 0 extra warm across redraw, reopen and Dock IDs. Replacements, missing path, symbols, delayed old source and \(kept.count) retained")
}

@discardableResult
private func stats(_ label: String, _ samples: [Double]) -> Double {
    check(!samples.isEmpty, "missing samples")
    let sorted = samples.sorted()
    let median = sorted[(sorted.count - 1) / 2]
    let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
    print("\(label), n=\(sorted.count), median \(ms(median)), p95 \(ms(p95))")
    return p95
}

private func bench() {
    let calls = Log()
    let cache = PetalIcons(version: { _ in nil }, lookup: { path in
        calls.add(path)
        return NSWorkspace.shared.icon(forFile: path)
    })
    let cold = now
    _ = prepared(cache, fixtures)
    print("Cold fixture icon preparation including worker and main return \(ms(now - cold)), \(calls.all.count) lookups")
    let warm = (0..<200).map { _ -> Double in
        let start = now
        check(cache.icons(for: fixtures).count == 9, "wrong warm count")
        return now - start
    }
    stats("Warm nine-petal icon refresh, \(calls.all.count - 8) new lookups", warm)
    check(calls.all.count == 8, "warm icon lookup regression")

    // Both paths receive identical held motion. The control samples the latest
    // pointer on the original common-mode 60 Hz timer. Both use the same hit test.
    let old = Rig(), fast = Rig()
    old.press()
    fast.press()
    var pointer = origin
    old.monitor.onMove = { pointer = $0 }
    let poll = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in old.controller.move(to: pointer) }
    RunLoop.main.add(poll, forMode: .common)
    drain(0.22)
    var tOld = 0.0, tFast = 0.0
    var a = [Double](), b = [Double]()
    var expected = -1
    let oldObservation = old.model.$highlightedIndex.sink { i in
        if i == expected && tOld != 0 { a.append(now - tOld); tOld = 0 }
    }
    let fastObservation = fast.model.$highlightedIndex.sink { i in
        if i == expected && tFast != 0 { b.append(now - tFast); tFast = 0 }
    }
    var injected = 0
    let changes = Timer(timeInterval: 0.023, repeats: true) { timer in
        expected = injected % 9
        let p = petal(expected)
        tOld = now
        old.move(p)
        tFast = now
        fast.move(p)
        injected += 1
        if injected == 215 { timer.invalidate() }
    }
    RunLoop.main.add(changes, forMode: .common)
    waitFor("23 ms paired replay", timeout: 8) { injected == 215 }
    drain(0.03)
    changes.invalidate()
    poll.invalidate()
    oldObservation.cancel()
    fastObservation.cancel()
    old.release(origin)
    fast.release(origin)
    check(a.count >= 200 && b.count == 215, "too few observed model changes")
    let oldP95 = stats("Control 60 Hz common-mode injection to model", a)
    let newP95 = stats("Held movement injection to model", b)
    check(newP95 < oldP95 && newP95 < 0.010, "tracking missed target")

    var access = mockAccess()
    let blocked = Log()
    access.pid = { _ in
        blocked.add("started")
        Thread.sleep(forTimeInterval: 0.25)
        return nil
    }
    let r = Rig(access: access)
    var releases = [Double](), released = 0.0
    r.controller.onSelect = { item in
        releases.append(now - released)
        check(item == fixtures[1], "pending release wrong")
    }
    r.press()
    r.move(petal(0, 170))
    waitFor("pending discovery") { !blocked.all.isEmpty }
    for i in 0..<100 {
        if i > 0 { r.press(); r.move(petal(0, 170)) }
        released = now
        r.release(petal(1, 175))
    }
    check(releases.count == 100 && stats("Warm release to inert action, pending discovery", releases) < 0.01,
          "release missed target")

    let p = Rig()
    p.press()
    p.expand()
    for i in 0...1 {
        p.move(sub(i))
        waitFor("cache fill") { p.controller.previewModel.visible }
    }
    let samples = (0..<100).map { i -> Double in
        let before = p.controller.previewModel.image
        let start = now
        p.move(sub(i % 2))
        let elapsed = now - start
        check(p.controller.previewPanel.isVisible && p.controller.previewModel.image !== before, "cache swap")
        return elapsed
    }
    p.release(origin)
    check(stats("Cached hover to panel update", samples) < 0.05, "cached hover missed target")
    print("PASS bench. 23 ms scripted changes, synthetic thumbnails. No physical display or live capture latency measured.")
}

@MainActor
private func render<V: View>(_ view: V, scale: CGFloat = 1) -> CGImage {
    let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
    renderer.scale = scale
    guard let image = renderer.cgImage else { fatalError("SwiftUI fixture render failed") }
    return image
}

private func save(_ image: CGImage, _ url: URL) throws {
    let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
    try data.write(to: url)
    print("\(url.lastPathComponent) \(image.width)x\(image.height)")
}

@MainActor
private func coloredIcons() -> PetalIcons {
    let symbols = ["paintpalette.fill", "paperplane.fill", "camera.fill", "headphones",
                   "map.fill", "cloud.fill", "calendar", "pencil.tip"]
    let colors: [Color] = [.orange, .blue, .pink, .indigo, .teal, .cyan, .red, .green]
    let images = symbols.enumerated().map { i, name in
        render(ZStack {
            RoundedRectangle(cornerRadius: 9).fill(colors[i])
            Image(systemName: name).font(.system(size: 21, weight: .medium)).foregroundStyle(.white)
        }.frame(width: 38, height: 38), scale: 2)
    }
    return PetalIcons(version: { _ in nil }, lookup: { path in
        let index = (0..<8).first { app($0).url.path == path }!
        return NSImage(cgImage: images[index], size: CGSize(width: 38, height: 38))
    })
}

private let backdrop = Color(red: 0.085, green: 0.103, blue: 0.16)

// Render only the production SwiftUI layers against a synthetic background.
// No pixels from the desktop, WindowServer, or another process are read.
@MainActor
private func stills(_ rig: Rig, _ stage: String, _ folder: URL) throws {
    let copy = FlowerModel()
    copy.theme = rig.model.theme
    copy.items = rig.model.items
    copy.icons = rig.model.icons
    copy.highlightedIndex = rig.model.highlightedIndex
    copy.subItems = rig.model.subItems
    copy.subHighlightedIndex = rig.model.subHighlightedIndex
    copy.expandedIndex = rig.model.expandedIndex
    copy.visible = rig.model.visible
    let panel = rig.controller.previewPanel
    let ring = FlowerView(model: copy)
    for scale in 1...2 {
        let suffix = "\(rig.theme.id)-\(stage)-\(scale)x.png"
        let image: CGImage
        if stage == "preview" {
            let card = PreviewView(model: rig.controller.previewModel)
                .frame(width: panel.frame.width, height: panel.frame.height)
            let dx = panel.frame.midX - rig.controller.panel.frame.midX
            let dy = rig.controller.panel.frame.midY - panel.frame.midY
            let bounds = CGRect(x: -220, y: -220, width: 440, height: 440).union(
                CGRect(x: dx - panel.frame.width / 2, y: dy - panel.frame.height / 2,
                       width: panel.frame.width, height: panel.frame.height))
            let view = ZStack {
                ring.offset(x: -bounds.midX, y: -bounds.midY)
                card.offset(x: dx - bounds.midX, y: dy - bounds.midY)
            }
            .frame(width: bounds.width + 40, height: bounds.height + 40)
            .background(backdrop)
            image = render(view, scale: CGFloat(scale))
            try save(render(card.background(backdrop), scale: CGFloat(scale)),
                     folder.appendingPathComponent("\(rig.theme.id)-thumbnail-\(scale)x.png"))
        } else {
            image = render(ring.frame(width: 448, height: 448).background(backdrop), scale: CGFloat(scale))
        }
        try save(image, folder.appendingPathComponent(suffix))
    }
}

// Comparison is explicitly modeled time, separate from measured native drawing.
// Both sides use identical product geometry to isolate the spring response.
@MainActor
private func motion(_ rig: Rig, _ folder: URL) throws {
    let snapshot = FlowerModel()
    snapshot.items = rig.model.items
    snapshot.icons = rig.model.icons
    snapshot.theme = rig.theme
    snapshot.visible = true
    func progress(_ t: Double, response: Double) -> Double {
        let z = FlowerView.damping
        let omega = 2 * Double.pi / response
        let d = sqrt(1 - z * z)
        let phase = omega * d * t
        return 1 - exp(-z * omega * t) * (cos(phase) + z / d * sin(phase))
    }
    func frame(_ milliseconds: Int) -> CGImage {
        let seconds = Double(milliseconds) / 1000
        let old = progress(seconds, response: 0.30)
        let new = progress(seconds, response: FlowerView.response)
        let comparison = VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Original").frame(width: 324)
                Text("Faster spring").frame(width: 324)
            }
            .font(.system(size: 20, weight: .semibold))
            HStack(spacing: 0) {
                FlowerRing(model: snapshot, progress: old)
                    .frame(width: 324, height: 310)
                FlowerRing(model: snapshot, progress: new)
                    .frame(width: 324, height: 310)
            }
            Text("Modeled opening  ·  \(milliseconds) ms  ·  4× slower")
                .font(.system(size: 15, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }.padding(.vertical, 20).foregroundStyle(.white).background(backdrop)
        return render(comparison)
    }
    let url = folder.appendingPathComponent("opening-comparison.gif")
    let times = Array(stride(from: 0, through: 320, by: 10))
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString,
                                                       times.count, nil)!
    CGImageDestinationSetProperties(destination,
        [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    for t in times {
        let image = frame(t)
        if [30, 60, 100, 150, 240].contains(t) {
            try save(image, folder.appendingPathComponent("opening-\(t)ms.png"))
        }
        let delay = t == times.last ? 1.0 : 0.04
        CGImageDestinationAddImage(destination, image,
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
    }
    check(CGImageDestinationFinalize(destination), "GIF output failed")
    print("Modeled spring comparison, response 0.30 and \(FlowerView.response), damping \(FlowerView.damping), 10 ms steps at 4x slowdown, 1 s final hold")
}

@MainActor
private func smoke() throws {
    check(FlowerView.response == 0.14 && FlowerView.damping == 0.72, "unapproved spring")
    let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let initialActive = NSApp.isActive
    let initialKey = NSApp.keyWindow
    let icons = coloredIcons()
    _ = prepared(icons, fixtures)
    let rig = Rig(icons: icons, native: true)
    let c = rig.controller
    let nativeDraw = rig.model.onDraw!
    var draws = [(UUID, UUID?, Double)]()
    // Observe only native draw calls. No synthetic acknowledgement in this scenario.
    rig.model.onDraw = { session, fan in
        draws.append((session, fan, now))
        nativeDraw(session, fan)
    }
    var ordered = 0.0
    let observation = rig.model.$visible.sink { visible in
        if visible && c.panel.isVisible { ordered = now }
    }
    func checkFocus() {
        check(!c.panel.canBecomeKey && !c.previewPanel.canBecomeKey && !c.panel.isKeyWindow &&
              !c.previewPanel.isKeyWindow && NSApp.isActive == initialActive && NSApp.keyWindow === initialKey,
              "overlay took focus")
    }
    func open(_ name: String) {
        ordered = 0
        let start = now
        rig.press()
        let returned = now
        let id = rig.model.session
        waitFor("native ring draw") { draws.contains { $0.0 == id && $0.1 == nil } }
        let first = draws.first { $0.0 == id }!.2
        check(ordered >= start && rig.model.visible && c.panel.isVisible, "missing native presentation")
        print("\(name) press -> handler return \(ms(returned - start)), ordered/model visible \(ms(ordered - start)), first native view draw \(ms(first - start))")
        checkFocus()
    }
    open("Cold panel, prepared icons")
    for theme in [FlowerTheme.iris, .default] {
        rig.move(petal(0))
        drain(0.21)
        check(rig.model.theme == theme && rig.model.highlightedIndex == 0, "theme or aim")
        try stills(rig, "ring", folder)
        if theme == .iris { try motion(rig, folder) }
        let start = now
        rig.move(petal(0, 165))
        waitFor("real native fan draw") {
            guard let fan = rig.model.subItems.first?.id else { return false }
            return draws.contains { $0.1 == fan }
        }
        print("\(theme.name) outward aim to native fan draw \(ms(draws.last!.2 - start))")
        rig.move(sub(2))
        try stills(rig, "fan", folder)
        rig.move(sub(1))
        waitFor("thumbnail") { c.previewModel.visible && c.previewPanel.isVisible }
        checkFocus()
        try stills(rig, "preview", folder)
        rig.move(origin)
        check(!c.previewPanel.isVisible && rig.model.expandedIndex == nil, "return failed")
        rig.move(petal(0, 175))
        waitFor("second native fan draw") {
            guard let fan = rig.model.subItems.first?.id else { return false }
            return draws.contains { $0.1 == fan }
        }
        let expected = rig.model.subItems[0]
        guard case .focusWindow(let ref) = expected.action else { check(false, "wrong fixture"); return }
        check(ref.element === handles[0] && rig.actions.isEmpty, "wrong target or early action")
        rig.release(sub(0))
        check(rig.actions == [expected], "native draw did not select exactly the fixture window")
        print("\(theme.name) real draw -> one \(expected.name) action, no primary/New Window fallback")
        rig.actions.removeAll()
        rig.theme = .default
        open("Immediate warm reopen")
        drain(0.22)
        check(c.panel.isVisible && rig.model.visible && !c.previewPanel.isVisible, "late close or stale preview")
    }
    rig.release(origin)
    drain(0.24)
    observation.cancel()
    checkFocus()
    check(!c.panel.isVisible && !c.previewPanel.isVisible && rig.actions.isEmpty, "stuck overlay")
    print("PASS smoke. Nonactivating accessory, unchanged key window/active state, native draws (not physical pixels), 1x and 2x synthetic SwiftUI renders.")
}
