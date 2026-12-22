import AppKit
import ApplicationServices

/// Reads a running app's open windows and drives per-window actions via the Accessibility API.
///
/// The app already holds Accessibility permission (its global `CGEventTap` needs it), which is
/// exactly what `AXUIElement` queries and actions require — so no extra entitlement is involved.
/// Window lists are a single snapshot taken when a petal is drilled into; we never poll.
enum WindowEnumerator {
    /// A standard window of a running app, captured at drill-in time.
    struct OpenWindow {
        let title: String
        let element: AXUIElement
        let pid: pid_t
    }

    // MARK: - Resolve the running app

    static func runningApp(for app: AppItem) -> NSRunningApplication? {
        if let bundleID = Bundle(url: app.url)?.bundleIdentifier {
            if let match = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                return match
            }
        }
        // Fallback for bundles without a readable identifier: match by bundle URL.
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL == app.url }
    }

    /// Only the system calls are substitutable. Time limits, filtering, order,
    /// focus sequencing and the seven-window cap stay in the production path.
    struct Access {
        var pid: (AppItem) -> pid_t? = { runningApp(for: $0)?.processIdentifier }
        var application: (pid_t) -> AXUIElement = AXUIElementCreateApplication
        var timeout: (AXUIElement, Float) -> AXError = AXUIElementSetMessagingTimeout
        var read: (AXUIElement, String) -> CFTypeRef? = { element, key in
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value
        }
        var activate: (pid_t) -> Void = { pid in
            NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateIgnoringOtherApps])
        }
        var write: (AXUIElement, String, Bool) -> Void = { element, key, value in
            AXUIElementSetAttributeValue(element, key as CFString, value ? kCFBooleanTrue : kCFBooleanFalse)
        }
        var perform: (AXUIElement, String) -> Void = { element, action in
            AXUIElementPerformAction(element, action as CFString)
        }
    }

    /// Called from the discovery worker. Share one deadline across the entire
    /// snapshot, including failed reads. AX timeouts apply to one element only.
    static func windows(for app: AppItem, access: Access = Access()) -> [OpenWindow] {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.25
        func prepare(_ element: AXUIElement) -> Bool {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0, !Task.isCancelled else { return false }
            return access.timeout(element, Float(min(remaining, 0.25))) == .success
        }

        guard !Task.isCancelled, let pid = access.pid(app) else { return [] }
        let axApp = access.application(pid)
        guard prepare(axApp),
              let list = access.read(axApp, kAXWindowsAttribute) as? [AXUIElement] else { return [] }

        var result: [OpenWindow] = []
        for window in list {
            if result.count == 7 { break }
            if Task.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline { break }
            guard prepare(window) else { continue }
            if let role = access.read(window, kAXSubroleAttribute) as? String,
               role != kAXStandardWindowSubrole { continue }
            // Include minimized windows and supply the app name for an untitled window.
            guard prepare(window) else { continue }
            let title = access.read(window, kAXTitleAttribute) as? String
            result.append(OpenWindow(title: title.flatMap { $0.isEmpty ? nil : $0 } ?? app.name,
                                     element: window, pid: pid))
        }
        return result
    }

    // MARK: - Actions

    // An in-flight AX call cannot be withdrawn. Let it finish before the next
    // window's writes, and skip every remaining step of a superseded selection.
    private static let focusWork = LatestWork<Void>(maxActive: 1)

    static func cancelPendingFocus() {
        focusWork.cancel()
    }

    /// Activate once on main. A slow target must not stall the next gesture.
    static func focus(window element: AXUIElement, pid: pid_t, access: Access = Access()) {
        access.activate(pid)
        focusWork.submit({
            guard !Task.isCancelled, access.timeout(element, 0.25) == .success,
                  !Task.isCancelled else { return }
            access.write(element, kAXMinimizedAttribute, false)
            guard !Task.isCancelled else { return }
            access.write(element, kAXMainAttribute, true)
            guard !Task.isCancelled else { return }
            access.perform(element, kAXRaiseAction)
        }, publish: { _ in })
    }

    /// Open a new window for the app. If it isn't running, launching it yields a window;
    /// if it is, find and press its "New Window"-style menu item (more robust than ⌘N,
    /// which apps rebind freely).
    static func newWindow(for app: AppItem) {
        guard let running = runningApp(for: app) else {
            AppLauncher.launch(app)
            return
        }
        running.activate(options: [.activateIgnoringOtherApps])
        let pid = running.processIdentifier
        // Activation + menu traversal can take a beat; do it off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            guard let item = findNewWindowMenuItem(pid: pid) else {
                NSLog("FlowerHUD: no 'New Window' menu item found for \(app.name)")
                return
            }
            AXUIElementPerformAction(item, kAXPressAction as CFString)
        }
    }

    // MARK: - Menu lookup

    /// Locate a "New Window"-style menu item: prefer the File menu, then scan all top-level menus.
    private static func findNewWindowMenuItem(pid: pid_t) -> AXUIElement? {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.5)

        var menuBarRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBar = ifAXElement(menuBarRef) else { return nil }

        let topLevel = children(of: menuBar)
        // Prefer "File", then everything else.
        let ordered = topLevel.sorted { a, _ in title(of: a)?.caseInsensitiveCompare("File") == .orderedSame }
        for menuBarItem in ordered {
            // Each menu-bar item has a single submenu child holding the actual menu items.
            for menu in children(of: menuBarItem) {
                if let hit = searchMenu(menu) { return hit }
            }
        }
        return nil
    }

    /// Recursively search a menu (and its submenus) for a matching item.
    private static func searchMenu(_ menu: AXUIElement) -> AXUIElement? {
        for item in children(of: menu) {
            if let t = title(of: item), matchesNewWindow(t) { return item }
            // Descend into nested submenus.
            for sub in children(of: item) {
                if let hit = searchMenu(sub) { return hit }
            }
        }
        return nil
    }

    private static func matchesNewWindow(_ title: String) -> Bool {
        let t = title.lowercased()
        if t == "new window" { return true }
        return t.contains("new") && t.contains("window")
    }

    // MARK: - AX helpers

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &ref) == .success,
              let kids = ref as? [AXUIElement] else { return [] }
        return kids
    }

    private static func title(of element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &ref) == .success
        else { return nil }
        return ref as? String
    }

    /// Narrow a copied attribute value to an AXUIElement (CFTypeRef bridging guard).
    private static func ifAXElement(_ ref: CFTypeRef?) -> AXUIElement? {
        guard let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }
}
