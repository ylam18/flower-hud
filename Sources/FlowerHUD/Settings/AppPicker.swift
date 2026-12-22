import AppKit
import SwiftUI

/// One presentation, including staged choices that survive a search change.
final class AppPicker: ObservableObject, Identifiable {
    enum Mode {
        case add([PetalItem])
        case target
    }

    private let source: AppCatalog.Source
    private let catalog = AppCatalog()
    private let existing: Set<String>
    private let apply: ([AppItem]) -> Bool
    let single: Bool
    @Published private(set) var results: [AppItem] = []
    @Published private(set) var selected: [AppItem] = []
    @Published private(set) var loading = false
    @Published private(set) var notice: String?
    @Published private(set) var cursor: String?
    @Published var query = "" { didSet { cursor = nil } }
    private var open = true
    private var locations: [String: String] = [:]
    private var hints: [String: String] = [:]

    init(source: AppCatalog.Source, mode: Mode, apply: @escaping ([AppItem]) -> Bool) {
        self.source = source
        self.apply = apply
        switch mode {
        case .add(let items):
            existing = Set(items.compactMap { $0.appURL?.appLocation })
            single = false
        case .target:
            existing = []
            single = true
        }
        load()
    }

    var filtered: [AppItem] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? results : results.filter {
            $0.name.localizedStandardContains(text)
                || $0.url.deletingPathExtension().lastPathComponent.localizedStandardContains(text)
        }
    }

    var action: String {
        if single { return "Choose" }
        switch selected.count {
        case 0: return "Add Apps"
        case 1: return "Add 1 App"
        default: return "Add \(selected.count) Apps"
        }
    }

    func load() {
        guard open, !loading else { return }
        loading = true
        catalog.load(source.discover) { [weak self] apps, paths in
            guard let self, self.open else { return }
            self.locations.merge(paths) { staged, _ in staged }
            self.update(self.selected + apps)
            self.loading = false
        }
    }

    private func update(_ apps: [AppItem]) {
        var seen = Set<String>()
        results = apps.filter { app in
            guard let path = locations[app.id], seen.insert(path).inserted else { return false }
            return true
        }.sorted(by: AppCatalog.ordered)
        hints = [:]
        for group in Dictionary(grouping: results, by: { $0.name.lowercased() }).values where group.count > 1 {
            for item in group {
                let dir = item.url.deletingLastPathComponent()
                let others = group.filter { $0.id != item.id }
                var depth = 1
                while depth < dir.pathComponents.count && others.contains(where: {
                    $0.url.deletingLastPathComponent().pathComponents.suffix(depth) == dir.pathComponents.suffix(depth)
                }) { depth += 1 }
                hints[item.id] = others.contains { $0.url.deletingLastPathComponent() == dir }
                    ? item.url.lastPathComponent : dir.pathComponents.suffix(depth).joined(separator: "/")
            }
        }
    }

    func hint(_ item: AppItem) -> String? { hints[item.id] }
    func inFlower(_ item: AppItem) -> Bool { locations[item.id].map(existing.contains) == true }
    func checked(_ item: AppItem) -> Bool { selected.contains { $0.id == item.id } }

    func move(_ delta: Int) {
        let choices = filtered.filter { !inFlower($0) }
        guard let first = choices.first else { return }
        let index = choices.firstIndex { $0.id == cursor }
        cursor = index.map { choices[min(max($0 + delta, 0), choices.count - 1)].id } ?? first.id
    }

    func toggleCursor() {
        if cursor == nil { move(1) }
        if let item = filtered.first(where: { $0.id == cursor }) { toggle(item) }
    }

    func toggle(_ item: AppItem) {
        guard open, !inFlower(item), let location = locations[item.id] else { return }
        notice = nil
        cursor = item.id
        if checked(item) {
            selected.removeAll { $0.id == item.id }
        } else if let valid = source.validate(item.url), valid.url.appLocation == location {
            selected = single ? [valid] : selected + [valid]
        } else {
            missing([item.id])
        }
    }

    private func missing(_ ids: Set<String>) {
        selected.removeAll { ids.contains($0.id) }
        for id in ids { locations[id] = nil }
        update(results.filter { !ids.contains($0.id) })
        cursor = nil
        notice = "An app is no longer available."
    }

    func drop(_ urls: [URL]) -> Bool {
        guard open, !urls.isEmpty, !single || urls.count == 1 else { return false }
        var added = false
        for url in urls {
            guard let app = source.validate(url) else { continue }
            let path = app.url.appLocation
            guard !existing.contains(path), !selected.contains(where: { $0.url.appLocation == path }) else {
                continue
            }
            let choice = results.first { locations[$0.id] == path } ?? app
            if !results.contains(where: { $0.id == choice.id }) {
                locations[choice.id] = path
                update(results + [choice])
            }
            toggle(choice)
            if checked(choice) { added = true }
        }
        if !added { notice = "Drop a new local app here." }
        return added
    }

    func cancel() {
        open = false
        catalog.cancel()
        selected = []
    }

    func confirm() -> Bool {
        guard open, !selected.isEmpty else { return false }
        let unavailable = selected.filter {
            guard let valid = source.validate($0.url) else { return true }
            return valid.url.appLocation != locations[$0.id]
        }
        guard unavailable.isEmpty else {
            missing(Set(unavailable.map(\.id)))
            return false
        }
        guard apply(selected) else {
            notice = "Couldn’t save. Close and retry in Settings."
            return false
        }
        cancel()
        return true
    }
}

struct AppPickerView: View {
    @ObservedObject var picker: AppPicker
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            SearchField(picker: picker, confirm: confirm, cancel: cancel)
                .frame(height: 30)
                .padding(12)
            if picker.loading && picker.results.isEmpty {
                ProgressView("Finding apps…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if picker.filtered.isEmpty {
                VStack(spacing: 10) {
                    Text(picker.results.isEmpty ? "No apps found" : "No matches").font(.headline)
                    Text("You can also drop an app here.").foregroundStyle(.secondary)
                    if picker.results.isEmpty { Button("Try Again", action: picker.load) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(picker.filtered) { app in
                                result(app)
                            }
                        }.padding(.horizontal, 6)
                    }
                    .onChange(of: picker.cursor) { if let id = $0 { proxy.scrollTo(id) } }
                    .onChange(of: picker.query) { _ in
                        if let id = picker.filtered.first?.id { proxy.scrollTo(id, anchor: .top) }
                    }
                }
            }
            Divider()
            if let notice = picker.notice { Text(notice).font(.caption).padding(.top, 6) }
            HStack {
                Text("↩ Select").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(picker.action + "  ⌘↩", action: confirm)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(picker.selected.isEmpty)
            }.padding(12)
        }
        .frame(width: 328, height: 406)
        .background(Color(nsColor: .textBackgroundColor))
        .dropDestination(for: URL.self) { urls, _ in picker.drop(urls) }
        .onDisappear { picker.cancel() }
    }

    private func result(_ app: AppItem) -> some View {
        let selected = picker.checked(app)
        let disabled = picker.inFlower(app)
        return Button { picker.toggle(app) } label: {
            HStack(spacing: 10) {
                Image(nsImage: app.icon).resizable().frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).lineLimit(1).truncationMode(.middle)
                    if let hint = picker.hint(app) {
                        Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer()
                if disabled {
                    Text("In Flower").font(.caption)
                } else {
                    Image(systemName: selected
                          ? (picker.single ? "checkmark.circle.fill" : "checkmark.square.fill")
                          : (picker.single ? "circle" : "square"))
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        .font(.system(size: 16))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 42)
            .background(picker.cursor == app.id ? Color.accentColor.opacity(0.13) : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel([app.name, picker.hint(app)].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(disabled ? "In Flower" : selected ? "Selected" : "Not selected")
    }

    private func cancel() { picker.cancel(); close() }
    private func confirm() { if picker.confirm() { close() } }
}

/// Keep the insertion point in search while the arrow keys navigate results.
private final class PickerSearchField: NSSearchField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "a", let editor = currentEditor() {
            editor.selectAll(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct SearchField: NSViewRepresentable {
    let picker: AppPicker
    let confirm: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSSearchField {
        let field = PickerSearchField()
        field.placeholderString = "Search apps"
        field.setAccessibilityLabel("Search apps")
        field.delegate = context.coordinator
        field.controlSize = .large
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != picker.query { field.stringValue = picker.query }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        let view: SearchField
        init(_ view: SearchField) { self.view = view }
        func controlTextDidChange(_ obj: Notification) {
            if let field = obj.object as? NSSearchField { view.picker.query = field.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveDown(_:)): view.picker.move(1)
            case #selector(NSResponder.moveUp(_:)): view.picker.move(-1)
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.command) == true { view.confirm() }
                else { view.picker.toggleCursor() }
            case #selector(NSResponder.cancelOperation(_:)): view.cancel()
            default: return false
            }
            return true
        }
    }
}
