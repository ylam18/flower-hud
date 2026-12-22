import AppKit
import SwiftUI

/// The only live implementation is assembled at the application's entry point.
struct SettingsActions {
    let trusted: () -> Bool
    let previews: () -> Bool
    let openAccessibility: () -> Void
    let openRecording: () -> Void
    let relaunch: () -> Void
    let completed: () -> Bool
    let complete: () -> Void
    let loginEnabled: () -> Bool
    let setLogin: (Bool) -> Void
    let quit: () -> Void
    let logo: NSImage
    let catalog: AppCatalog.Source
}

final class SettingsPresenter: NSObject, NSMenuDelegate, NSWindowDelegate {
    let model: SettingsModel
    let menu = NSMenu()
    private let access = NSMenuItem(title: "Enable Accessibility…", action: #selector(enable), keyEquivalent: "")
    private(set) var window: NSWindow?
    let onboarding: OnboardingController
    let prompt: AccessibilityPromptController

    init(store: PresetStore, actions: SettingsActions) {
        model = SettingsModel(store: store, actions: actions)
        onboarding = OnboardingController(actions: actions)
        prompt = AccessibilityPromptController(actions: actions)
        super.init()
        menu.delegate = self
        let title = menu.addItem(withTitle: "Flower", action: nil, keyEquivalent: "")
        let logo = actions.logo.copy() as? NSImage
        logo?.size = NSSize(width: 22, height: 22)
        title.image = logo
        title.isEnabled = false
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        access.target = self
        menu.addItem(access)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Flower", action: #selector(quit), keyEquivalent: "q").target = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        access.isHidden = model.actions.trusted()
    }

    @objc private func enable() { model.permissions.openAccessibility() }
    @objc private func quit() { model.actions.quit() }

    @objc func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        if window == nil {
            let view = NSHostingView(rootView: SettingsView(model: model, store: model.store))
            view.sizingOptions = []
            let minimum = NSSize(width: 720, height: 510)
            let win = NSWindow(contentRect: NSRect(origin: .zero, size: minimum),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                               backing: .buffered, defer: false)
            win.title = "Flower Settings"
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.titlebarSeparatorStyle = .none
            view.frame = win.contentView!.bounds
            view.autoresizingMask = [.width, .height]
            win.contentView?.addSubview(view)
            win.setContentSize(minimum)
            win.minSize = minimum
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.center()
            window = win
        }
        model.refresh()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) { model.refresh() }

    func windowWillClose(_ notification: Notification) {
        model.dismissPicker()
        model.recorder.cancel()
    }
}

final class SettingsModel: ObservableObject {
    enum Page: String, CaseIterable {
        case general = "General", items = "Items", theme = "Theme"
        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .items: return "square.grid.2x2"
            case .theme: return "paintpalette"
            }
        }
    }
    enum Sheet: Identifiable {
        case command(ItemPosition?), recoverCommand(PetalItem), saved
        var id: String {
            switch self {
            case .command(let row): return row.map { "\($0.index)-\($0.item.id)" } ?? "new"
            case .recoverCommand(let draft): return "recover-\(draft.id)"
            case .saved: return "saved"
            }
        }
    }

    let store: PresetStore
    let actions: SettingsActions
    let permissions: PermissionModel
    let recorder = RecorderModel()
    @Published var page = Page.general
    @Published var login = false
    @Published var picker: AppPicker?
    @Published var sheet: Sheet?
    @Published var emptyDock = false
    var dragging = false
    weak var table: NSTableView?

    init(store: PresetStore, actions: SettingsActions) {
        self.store = store
        self.actions = actions
        permissions = PermissionModel(actions: actions)
    }

    func select(_ page: Page) {
        self.page = page
        refresh()
    }

    func refresh() {
        permissions.refresh()
        login = actions.loginEnabled()
        if page == .items && picker == nil && sheet == nil && !dragging {
            store.enterItems()
        }
    }

    func changeLogin(_ enabled: Bool) {
        actions.setLogin(enabled)
        login = actions.loginEnabled()
    }

    func editCommand(_ row: ItemPosition?) {
        guard store.problem == nil else { return }
        if let row, !row.matches(store.items) || !row.item.isCommand { return }
        sheet = .command(row)
    }

    func submitCommand(_ item: PetalItem) -> Bool {
        guard case .command(let existing) = sheet, store.problem == nil else { return false }
        // A pending write belongs to this draft only if this attempt created it.
        return store.saveCommand(item, replacing: existing) || store.hasPendingChange
    }

    func retrySave() {
        if let draft = store.retry() { sheet = .recoverCommand(draft) }
        refresh()
    }

    func addApps() {
        picker = AppPicker(source: actions.catalog, mode: .add(store.items), apply: store.addApps)
    }

    func dismissPicker() {
        guard let picker else { return }
        picker.cancel()
        self.picker = nil
        DispatchQueue.main.async { [weak self] in
            if let table = self?.table { table.window?.makeFirstResponder(table) }
        }
    }
}
