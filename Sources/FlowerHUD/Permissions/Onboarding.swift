import AppKit
import SwiftUI

/// First-run setup owns the checklist only. AppDelegate still owns the tap.
final class OnboardingController: NSObject, NSWindowDelegate {
    private(set) var window: NSWindow?
    let model: PermissionModel
    private var poll: Timer?
    private static let completedKey = "FlowerHUDHasCompletedOnboarding"

    init(actions: SettingsActions) { model = PermissionModel(actions: actions) }

    static var hasCompleted: Bool { UserDefaults.standard.bool(forKey: completedKey) }
    static func markCompleted() { UserDefaults.standard.set(true, forKey: completedKey) }
    var hasCompleted: Bool { model.actions.completed() }

    func show() {
        if window == nil {
            model.refresh()
            let view = OnboardingView(model: model) { [weak self] in self?.finish() }
            let win = setupWindow("Welcome to Flower", view: view)
            win.delegate = self
            window = win
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.model.refresh() }
            RunLoop.main.add(timer, forMode: .common)
            poll = timer
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func finish() {
        model.actions.complete()
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        poll?.invalidate()
        poll = nil
        window = nil
    }
}

func setupWindow<Content: View>(_ title: String, view: Content) -> NSWindow {
    let window = NSWindow(contentViewController: NSHostingController(rootView: view))
    window.title = title
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.styleMask = [.titled, .closable]
    window.isReleasedWhenClosed = false
    window.level = .floating
    window.center()
    return window
}

final class PermissionModel: ObservableObject {
    let actions: SettingsActions
    @Published private(set) var accessibility = false
    @Published private(set) var previews = false
    @Published private(set) var visitedRecording = false

    init(actions: SettingsActions) { self.actions = actions }

    func refresh() {
        let access = actions.trusted(), recording = actions.previews()
        if accessibility != access { accessibility = access }
        if previews != recording { previews = recording }
    }

    func openAccessibility() { actions.openAccessibility() }
    func openRecording() {
        visitedRecording = true
        actions.openRecording()
    }
}

struct SetupHeader: View {
    let actions: SettingsActions
    let title: String
    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: actions.logo).resizable().frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
            Text(title).font(.system(size: 17, weight: .semibold))
        }
    }
}

private struct OnboardingView: View {
    @ObservedObject var model: PermissionModel
    let finish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SetupHeader(actions: model.actions, title: "Welcome to Flower")
            PermissionRows(model: model)
            HStack {
                Spacer()
                Button("Done", action: finish).keyboardShortcut(.defaultAction).buttonStyle(FlowerButton())
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 22)
        .frame(width: 454)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct PermissionRows: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var model: PermissionModel

    var body: some View {
        VStack(spacing: 0) {
            row("Accessibility", "hand.raised", "Required for your shortcut to work.",
                model.accessibility, model.openAccessibility)
            Divider()
            row("Screen Recording", "display", "Optional for window previews.",
                model.previews, model.openRecording)
            if model.visitedRecording && !model.previews {
                Divider()
                HStack {
                    Text("After granting access, relaunch for previews.")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Relaunch", action: model.actions.relaunch)
                }.padding(.vertical, 12)
            }
        }
        .padding(.horizontal, 15)
        .flowerGroup()
    }

    private func row(_ title: String, _ icon: String, _ detail: String,
                     _ granted: Bool, _ open: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 16)).foregroundStyle(.secondary)
                .frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if granted {
                Label("Allowed", systemImage: "checkmark.circle")
                    .foregroundStyle(scheme == .dark ? Color(red: 0.39, green: 0.87, blue: 0.56)
                                     : Color(red: 0.01, green: 0.43, blue: 0.20))
                    .font(.callout)
                    .accessibilityLabel("\(title) allowed")
            } else {
                Button("Open Settings…", action: open)
                    .accessibilityLabel("Open \(title) settings")
            }
        }.frame(minHeight: 72)
    }
}
