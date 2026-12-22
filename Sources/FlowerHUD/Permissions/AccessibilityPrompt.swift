import AppKit
import SwiftUI

/// Returning users only. The existing Accessibility poll dismisses this window.
final class AccessibilityPromptController: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    private let actions: SettingsActions

    init(actions: SettingsActions) { self.actions = actions }

    func show() {
        if window == nil {
            let view = AccessibilityPromptView(actions: actions) { [weak self] in self?.dismiss() }
            let win = setupWindow("Enable Accessibility", view: view)
            win.delegate = self
            window = win
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func dismiss() { window?.close() }
    func windowWillClose(_ notification: Notification) { window = nil }
}

private struct AccessibilityPromptView: View {
    let actions: SettingsActions
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SetupHeader(actions: actions, title: "Enable Accessibility")
            Text("Turn on Flower in System Settings so your shortcut works again.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
                Button("Open Settings…", action: actions.openAccessibility)
                    .keyboardShortcut(.defaultAction).buttonStyle(FlowerButton())
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 22)
        .frame(width: 454)
        .background(Color(nsColor: .textBackgroundColor))
    }
}
