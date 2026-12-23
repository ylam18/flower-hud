import AppKit
import Combine
import SwiftUI

private enum Fault: Error { case injected }

private func check(_ condition: @autoclosure () throws -> Bool, _ label: String = #function, line: UInt = #line) {
    guard (try? condition()) == true else {
        print("FAIL \(label) at line \(line)")
        exit(1)
    }
}

private func app(_ name: String) -> AppItem {
    AppItem(url: URL(fileURLWithPath: "/Fixture/\(name).app"), name: name)
}

private let a = app("A"), b = app("B"), c = app("C"), d = app("D")
private let binding = Trigger.keyboard(keyCode: 123, modifiers: Trigger.modifierMask)
private let commands: [PetalItem] = [
    PetalItem(name: "Link", action: .openURL(url: URL(string: "https://example.org")!, inApp: b), symbolName: "link"),
    PetalItem(name: "Folder", action: .openPath(url: URL(fileURLWithPath: "/Fixture"))),
    PetalItem(name: "Desktop", action: .systemAction(.showDesktop)),
    PetalItem(name: "Shell", action: .runScript(kind: .shell, source: "fixture-only")),
    PetalItem(name: "Script", action: .runScript(kind: .appleScript, source: "not executable"))
]
private struct Old: Encodable {
    var sourceMode = "custom"
    var customItems: [PetalItem]? = []
    var customApps: [AppItem]?
    var trigger = binding
    var themeID: String? = "iris"

    func data() throws -> Data { try JSONEncoder().encode(self) }
}

private final class Fixture {
    let dir = PresetStore.fixtureRoot.appendingPathComponent(UUID().uuidString)
    var file: URL { dir.appendingPathComponent("config.json") }
    var dock = [a, b]

    init(_ old: Old? = nil) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        if let old { try old.data().write(to: file) }
    }

    func store() -> PresetStore {
        PresetStore(directory: dir, dock: { [self] in dock })
    }

    func bytes() throws -> Data { try Data(contentsOf: file) }

    func originals(_ prefix: String = "upgrade") throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(prefix + "-") }
    }

    func copy(_ id: UUID) -> URL { dir.appendingPathComponent("upgrade-\(id.uuidString).json") }

    func selected() throws -> URL {
        struct Metadata: Decodable { let recoveryID: UUID }
        return copy(try JSONDecoder().decode(Metadata.self, from: bytes()).recoveryID)
    }
}

private func names(_ items: [PetalItem]) -> [String] { items.map(\.name) }

private func scriptVariants(_ kind: ScriptKind) -> (PetalItem, PetalItem) {
    let first = PetalItem(name: "Fixture", action: .runScript(kind: kind, source: "\u{e9}"))
    var second = first
    second.action = .runScript(kind: kind, source: "e\u{301}")
    return (first, second)
}

private func scriptBytes(_ item: PetalItem?) -> [UInt8]? {
    guard case .runScript(_, let source) = item?.action else { return nil }
    return Array(source.utf8)
}

private func clearItems(_ store: PresetStore) {
    for (index, item) in store.items.enumerated().reversed() {
        check(store.remove(.init(index: index, item: item)))
    }
}

private func items() throws {
    for op in 0...3 {
        let f = try Fixture()
        let s = f.store()
        check(s.currentItems.map(\.appURL) == [a.url, b.url])
        s.enterItems()
        check(!FileManager.default.fileExists(atPath: f.file.path))
        f.dock = [b, c]
        s.enterItems()
        let initial = s.items
        check(names(initial) == ["B", "C"])
        check(!s.move(.init(index: 0, item: initial[0]), to: 0) && !s.addApps([b, c]))
        check(!FileManager.default.fileExists(atPath: f.file.path))
        s.setTheme(.rose)
        check(s.followsDock && s.items == initial && f.store().followsDock)
        f.dock = [d]
        let expected: [String]
        switch op {
        case 0: s.move(.init(index: 1, item: initial[1]), to: 0); expected = ["C", "B"]
        case 1: s.addApps([c, a, a]); expected = ["B", "C", "A"]
        case 2: s.remove(.init(index: 0, item: initial[0])); expected = ["C"]
        default: s.saveCommand(commands[0]); expected = ["B", "C", "Link"]
        }
        check(names(s.items) == expected && s.items == s.currentItems && !s.followsDock)
        let reopened = f.store()
        reopened.enterItems()
        check(reopened.items == s.items && reopened.currentItems == s.items)
        clearItems(reopened)
        f.dock = [c, d]
        let cleared = f.store()
        cleared.enterItems()
        check(cleared.items.isEmpty && cleared.currentItems.isEmpty && !cleared.followsDock)
        cleared.setTheme(.iris)
        check(f.store().currentItems.isEmpty)
        f.dock = []
        check(!cleared.copyFromDock() && cleared.items.isEmpty)
        f.dock = [d, a]
        check(cleared.copyFromDock() && !cleared.copyFromDock())
        check(names(f.store().currentItems) == ["D", "A"])
        check(try f.originals().isEmpty)
    }
    for preferenceFirst in [true, false] {
        let f = try Fixture(Old())
        let original = try f.bytes()
        var s = f.store()
        check(s.currentItems.isEmpty)
        if preferenceFirst {
            s.setTheme(.poppy)
            s = f.store()
            check(s.currentItems.isEmpty)
        } else { check(try f.bytes() == original) }
        f.dock = []
        let previous = try f.bytes()
        s.enterItems()
        check(try f.bytes() == previous && s.currentItems.isEmpty)
        f.dock = [d]
        s.enterItems()
        check(names(s.items) == ["D"] && names(s.currentItems) == ["D"])
        f.dock = [a]
        check(names(f.store().currentItems) == ["A"])
        check(try f.originals().count == 1)
    }
    let manual = try Fixture()
    manual.dock = []
    let s = manual.store()
    s.enterItems()
    check(s.items.isEmpty && s.addApps([a]))
    manual.dock = [d]
    check(names(manual.store().currentItems) == ["A"])
    print("PASS live refresh, no-ops, snapshot × 4, old empty with/without preference, empty Dock retry, clear, restart, copy and manual add")
}

private func compatibility() throws {
    let mixed = [PetalItem.app(a)] + commands + [.app(b)]
    for mode in ["custom", "dock"] {
        for old in [
            Old(sourceMode: mode, customItems: mixed),
            Old(sourceMode: mode, customItems: mixed, customApps: [d], themeID: nil),
            Old(sourceMode: mode, customItems: nil, customApps: [b, c])
        ] {
            let f = try Fixture(old)
            let s = f.store()
            let active = mode == "custom"
            let list = active ? s.currentItems : s.savedItems
            if let items = old.customItems { check(list == items) }
            else { check(list.compactMap(\.appURL) == [b.url, c.url]) }
            check(s.trigger == binding && s.themeID == (old.themeID ?? FlowerTheme.default.id))
            s.enterItems()
            if active { check(s.items == list && s.savedItems.isEmpty) }
            else { check(names(s.items) == ["A", "B"] && s.savedItems == list) }
            check(s.addApps([d]))
            let reopened = f.store()
            check(reopened.currentItems == s.items)
            if active { check(Array(s.items.dropLast()) == list); continue }
            let before = try f.bytes()
            check(reopened.savedItems == list && !reopened.items.contains(where: \.isCommand))
            check(try f.bytes() == before)
            reopened.beforeReplace = { throw Fault.injected }
            check(!reopened.importSaved() && reopened.savedItems == list)
            check(try f.bytes() == before && f.store().savedItems == list)
            reopened.beforeReplace = {}
            check(reopened.retry() == nil)
            let additions = list.filter { $0.isCommand || $0.appURL == c.url }
            check(reopened.items == s.items + additions && f.store().currentItems == reopened.items)
            check(f.store().savedItems.isEmpty && !reopened.importSaved())
        }
    }
    var conflict = commands[0]
    conflict.name = "Different"
    let f = try Fixture(Old(sourceMode: "dock", customItems: [commands[0], commands[0], conflict]))
    let s = f.store()
    s.enterItems()
    check(s.importSaved() && s.savedItems == [conflict] && !s.importSaved())
    check(f.store().savedItems == [conflict] && s.items.filter(\.isCommand) == [commands[0]])

    let first = commands[0]
    conflict.action = commands[3].action
    let active = try Fixture(Old(customItems: [first, conflict, commands[2]]))
    let store = active.store()
    let second = ItemPosition(index: 1, item: conflict)
    check(store.move(second, to: 2))
    check(active.store().currentItems == [first, commands[2], conflict])
    let before = try active.bytes()
    check(!store.remove(second) && !store.move(second, to: 0) && !store.saveCommand(conflict, replacing: second))
    check(try active.bytes() == before)
    let moved = ItemPosition(index: 2, item: conflict)
    let model = SettingsModel(store: store, actions: Effects().actions)
    model.editCommand(moved)
    var edited = conflict
    edited.name = "Revised"
    edited.action = commands[4].action
    check(model.submitCommand(edited))
    let reopened = active.store()
    check(reopened.items == [first, commands[2], edited])
    check(!reopened.remove(moved) && !reopened.saveCommand(conflict, replacing: moved))
    check(reopened.remove(.init(index: 2, item: edited)))
    check(active.store().currentItems == [first, commands[2]])
    print("PASS active conflicting UUIDs, ordered move, stale actions rejected, second payload edited and removed, first intact after reload")
    for kind in ScriptKind.allCases {
        let (original, other) = scriptVariants(kind)
        let dormant = try Fixture(Old(sourceMode: "dock", customItems: [original, original, other]))
        let list = dormant.store()
        list.enterItems()
        check(list.importSaved())
        let restored = dormant.store()
        check(restored.items.filter(\.isCommand) == [original] && scriptBytes(restored.items.last) == [0xc3, 0xa9])
        check(restored.savedItems == [other] && scriptBytes(restored.savedItems.first) == [0x65, 0xcc, 0x81])
        check(!restored.importSaved())
    }
    print("PASS same-ID scripts with distinct UTF-8 remain inactive conflicts, exact duplicates retire, both interpreters")
    print("PASS customItems, customApps, both, missing theme, mixed payloads and IDs, dormant cancel, durable retry, duplicate and conflict")
}

private func persistence() throws {
    let f = try Fixture(Old(customItems: commands))
    let original = try f.bytes()
    let s = f.store()
    var emitted: [Trigger] = []
    var attempts = 0
    let observer = s.$trigger.sink { emitted.append($0) }
    defer { observer.cancel() }
    check(try f.originals().isEmpty && f.bytes() == original)
    s.beforeReplace = { attempts += 1; throw Fault.injected }
    s.setTrigger(.default)
    s.setTheme(.daisy)
    check(try attempts == 1 && f.bytes() == original && s.problem == .write)
    check(s.trigger == binding && emitted == [binding] && s.themeID == "iris" && s.currentItems == commands)
    s.beforeReplace = { attempts += 1 }
    check(s.retry() == nil)
    check(attempts == 2 && emitted == [binding, .default] && f.store().trigger == .default)
    s.beforeReplace = { throw Fault.injected }
    let previous = try f.bytes()
    s.setTheme(.rose)
    check(try s.themeID == "iris" && f.bytes() == previous && emitted.last == s.trigger)
    s.beforeReplace = {}
    check(s.retry() == nil)
    check(s.themeID == "rose" && f.store().themeID == "rose")
    s.beforeRead = { throw Fault.injected }
    s.reload()
    check(!s.canStartOver && s.problem == .unreadable && s.currentItems == commands)
    s.startOver(confirmed: true)
    s.beforeRead = {}
    check(s.retry() == nil)
    check(s.problem == nil && s.currentItems == commands)
    let unreadable = try Fixture()
    try FileManager.default.createDirectory(at: unreadable.file, withIntermediateDirectories: false)
    let failed = unreadable.store()
    check(failed.problem == .unreadable && !failed.canStartOver)
    failed.startOver(confirmed: true)
    check(failed.problem == .unreadable)
    let malformed = Data([0xff, 0xfd, 0x00])
    try malformed.write(to: f.file)
    s.reload()
    check(s.currentItems == commands && s.canStartOver)
    let cold = f.store()
    check(names(cold.currentItems) == ["A", "B"] && cold.theme == .default && cold.trigger == .default)
    cold.setTheme(.iris)
    cold.setTrigger(binding)
    cold.startOver(confirmed: false)
    check(try f.bytes() == malformed && f.originals("reset").isEmpty)
    let other = Data("bad".utf8)
    try other.write(to: f.file)
    cold.startOver(confirmed: true)
    check(try f.bytes() == other && cold.canStartOver)
    cold.duringCopy = { _ in throw Fault.injected }
    cold.startOver(confirmed: true)
    check(try f.bytes() == other && cold.canStartOver)
    cold.duringCopy = { _ in }
    cold.beforeReplace = { throw Fault.injected }
    cold.startOver(confirmed: true)
    check(try f.bytes() == other && cold.canStartOver)
    let copies = try f.originals("reset").map { ($0, try Data(contentsOf: $0)) }
    cold.beforeReplace = {}
    cold.startOver(confirmed: true)
    check(!cold.canStartOver && cold.problem == nil && cold.addApps([d]))
    check(names(f.store().currentItems) == ["D"])
    for (path, contents) in copies { check(try Data(contentsOf: path) == contents) }
    let last = try f.originals("reset").first { url in !copies.contains { $0.0 == url } }!
    check(try Data(contentsOf: last) == other && privateMode(last))
    try malformed.write(to: f.file, options: .atomic)
    cold.reload()
    cold.startOver(confirmed: true)
    check(try f.originals("reset").count == copies.count + 2 && Data(contentsOf: last) == other)
    check(try f.originals("reset").contains { try Data(contentsOf: $0) == malformed })
    let race = try Fixture(Old(customItems: commands))
    let racing = race.store()
    let changed = try Old(customItems: [.app(d)]).data()
    racing.beforeReplace = { try changed.write(to: race.file, options: .atomic) }
    racing.setTheme(.rose)
    check(try race.bytes() == changed && racing.problem == .changed)
    check(names(racing.currentItems) == ["D"])

    let edit = try Fixture(Old(customItems: commands))
    let editing = edit.store()
    let model = SettingsModel(store: editing, actions: Effects().actions)
    var draft = commands[3]
    draft.name = "Revised"
    let originalRow = ItemPosition(index: 3, item: commands[3])
    model.editCommand(originalRow)
    editing.beforeReplace = { try changed.write(to: edit.file, options: .atomic) }
    check(!model.submitCommand(draft) && editing.problem == .changed && !editing.hasPendingChange)
    check(try model.sheet?.id == SettingsModel.Sheet.command(originalRow).id && edit.bytes() == changed)
    model.sheet = nil
    model.editCommand(nil)
    check(model.sheet == nil)
    model.retrySave()
    editing.beforeReplace = { throw Fault.injected }
    model.editCommand(nil)
    check(model.submitCommand(draft) && editing.hasPendingChange)
    check(!model.submitCommand(commands[1]))
    model.sheet = nil
    editing.beforeReplace = {}
    model.retrySave()
    check(model.sheet == nil && edit.store().items == editing.items && editing.items.last == draft)
    model.editCommand(nil)
    editing.beforeReplace = { throw Fault.injected }
    editing.setTheme(.rose)
    check(editing.hasPendingChange && !model.submitCommand(commands[1]))
    model.sheet = nil
    try changed.write(to: edit.file, options: .atomic)
    model.retrySave()
    check(try model.sheet == nil && editing.problem == .changed && edit.bytes() == changed)
    print("PASS rejected command keeps the draft, blocked editor, only its own pending save permits dismissal, retry preserves payload")
    try retryConflict()
    print("PASS missing/read error, read-only and last good, atomic failure, trigger emissions, retry, corrupt cancel, changed input, private reset, normal edit")
}

private func retryConflict() throws {
    for kind in ScriptKind.allCases {
        for adding in [false, true] {
            let (prior, revised) = scriptVariants(kind)
            let initial = adding ? [commands[0]] : [commands[0], prior]
            let fixture = try Fixture(Old(customItems: initial))
            let store = fixture.store()
            let editor = SettingsModel(store: store, actions: Effects().actions)
            editor.select(.items)
            let row = adding ? nil : ItemPosition(index: 1, item: prior)
            editor.editCommand(row)
            store.beforeReplace = { throw Fault.injected }
            check(editor.submitCommand(revised) && store.hasPendingChange && store.problem == .write)
            editor.sheet = nil // The submitted draft is now off screen.
            let newer = try Old(customItems: initial, themeID: "rose").data()
            if adding {
                editor.retrySave()
                check(store.hasPendingChange && editor.sheet == nil)
                store.beforeReplace = { try newer.write(to: fixture.file, options: .atomic) }
            } else {
                store.beforeReplace = {}
                try newer.write(to: fixture.file, options: .atomic)
            }
            editor.retrySave()
            check(try fixture.bytes() == newer && store.themeID == "rose" && store.problem == .changed)
            check(store.currentItems == initial && scriptBytes(store.currentItems.last) == scriptBytes(initial.last))
            guard case .recoverCommand(let draft) = editor.sheet else {
                check(false, "retry must return the unsaved command to the editor")
                return
            }
            check(draft == revised && scriptBytes(draft) == [0x65, 0xcc, 0x81])
            check(!store.hasPendingChange && !editor.submitCommand(draft))
            editor.sheet = nil // Discard the recovered draft.
            editor.retrySave()
            check(try store.problem == nil && editor.sheet == nil && fixture.bytes() == newer)

            editor.editCommand(row)
            store.beforeReplace = { throw Fault.injected }
            check(editor.submitCommand(revised) && store.hasPendingChange)
            editor.sheet = nil
            store.beforeReplace = {}
            editor.retrySave()
            let reopened = fixture.store()
            check(editor.sheet == nil && !store.hasPendingChange && store.problem == nil)
            check(reopened.themeID == "rose" && reopened.currentItems == [commands[0], revised])
            check(scriptBytes(reopened.items.last) == [0x65, 0xcc, 0x81])
        }
    }
    print("PASS retry conflict at both file checks, new and edited drafts, both interpreters, exact UTF-8, newer bytes intact, discard and normal retry")
}

private func privateMode(_ url: URL) throws -> Bool {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return attributes[.posixPermissions] as? Int == 0o600
}

private func rollback() throws {
    for old in [Old(sourceMode: "dock", customItems: commands), Old(customItems: nil, customApps: [a, b]),
                Old(customItems: commands)] {
        let f = try Fixture(old)
        let first = try f.bytes()
        let s = f.store()
        s.enterItems()
        s.beforeReplace = {
            let copy = try f.originals().first!
            check(try f.bytes() == first && Data(contentsOf: copy) == first && privateMode(copy))
        }
        check(s.addApps([c]))
        s.beforeReplace = {}
        let backupA = try f.selected()
        s.setTheme(.rose)
        let upgraded = try BaselineStore.decode(f.bytes())
        check(upgraded == ("custom", s.items, binding, "rose"))
        check(try f.originals().count == 1 && f.selected() == backupA)
        let second = try BaselineStore.resave(f.bytes(), theme: "daisy")
        try second.write(to: f.file, options: .atomic)
        let again = f.store()
        check(again.addApps([d]))
        let backupB = try f.selected()
        check(try backupB != backupA && Data(contentsOf: backupB) == second && privateMode(backupB))
        f.store().setTrigger(.default)
        check(try f.store().trigger == .default && f.selected() == backupB && f.originals().count == 2)
        for (copy, expected) in [(backupB, second), (backupA, first)] {
            try Data(contentsOf: copy).write(to: f.file, options: .atomic)
            check(try f.bytes() == expected)
            let restored = try BaselineStore.decode(f.bytes())
            if copy == backupA {
                check(restored.0 == old.sourceMode && restored.2 == binding && restored.3 == "iris")
                if let items = old.customItems { check(restored.1 == items) }
                else { check(restored.1.compactMap(\.appURL) == [a.url, b.url]) }
            } else { check(restored.1 == s.items && restored.3 == "daisy") }
        }
    }
    let verify = try Fixture(Old(sourceMode: "dock", customItems: commands))
    let source = try verify.bytes()
    let saving = verify.store()
    saving.enterItems()
    saving.beforeReplace = { try Data().write(to: verify.originals().first!) }
    check(!saving.addApps([d]))
    check(try verify.bytes() == source && saving.hasPendingChange)
    saving.beforeReplace = {}
    check(saving.retry() == nil)
    check(try Data(contentsOf: verify.selected()) == source && verify.originals().count == 2)
    let f = try Fixture(Old(sourceMode: "dock", customItems: commands))
    let original = try f.bytes()
    let s = f.store()
    s.enterItems()
    let ids = (0..<5).map { _ in UUID() }
    let prior = Data("unrelated".utf8)
    try prior.write(to: f.copy(ids[1]))
    try FileManager.default.createSymbolicLink(at: f.copy(ids[2]), withDestinationURL: f.copy(ids[1]))
    var next = [ids[0], ids[0], ids[1], ids[2], ids[3], ids[4]]
    s.newID = { next.removeFirst() }
    s.duringCopy = { fd in
        try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: original.prefix(4))
        throw Fault.injected
    }
    check(!s.addApps([c]))
    check(try f.bytes() == original && s.savedItems == commands)
    s.duringCopy = { _ in }
    s.beforeReplace = { throw Fault.injected }
    check(s.retry() == nil)
    check(try f.bytes() == original && Data(contentsOf: f.copy(ids[3])) == original)
    s.beforeReplace = {}
    check(s.retry() == nil)
    check(try f.selected() == f.copy(ids[4]) && Data(contentsOf: f.selected()) == original)
    check(try Data(contentsOf: f.copy(ids[0])) == original.prefix(4))
    check(try Data(contentsOf: f.copy(ids[1])) == prior)
    check(try FileManager.default.destinationOfSymbolicLink(atPath: f.copy(ids[2]).path) == f.copy(ids[1]).path)
    check(try Data(contentsOf: f.copy(ids[3])) == original && f.originals().count == 5)
    check(names(f.store().currentItems) == ["A", "B", "C"] && f.store().savedItems == commands)
    print("PASS baseline decoder, private originals before replacement, A→B upgrades, restore by ID, interruptions, collisions, symlink and retry")
}

@main
private enum FlowerSettings {
    static func main() {
        guard CommandLine.arguments.count == 2 else { exit(2) }
        let mode = CommandLine.arguments[1]
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build-bin/settings/\(UUID().uuidString)").resolvingSymlinksInPath()
        PresetStore.fixtureRoot = root
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            switch mode {
            case "items": try items()
            case "compatibility": try compatibility()
            case "persistence": try persistence()
            case "rollback": try rollback()
            case "catalog": try catalog()
            case "lifetime": lifetime()
            case "selection": try selection()
            case "controls", "ui", "--interactive":
                let app = NSApplication.shared
                app.setActivationPolicy(.accessory)
                app.finishLaunching()
                if mode == "--interactive" { try interactive() }
                else {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 90) { exit(124) }
                    if mode == "ui" { try ui() } else { try controls() }
                }
            default: exit(2)
            }
        } catch {
            print("FAIL \(mode) unexpected error \(type(of: error))")
            exit(1)
        }
    }
}
private func makeApp(_ directory: URL, _ name: String, label: String? = nil,
                     packageType: String = "APPL", identifier: String = "test.flower." + UUID().uuidString) throws -> URL {
    let bundle = directory.appendingPathComponent(name + ".app", isDirectory: true)
    let contents = bundle.appendingPathComponent("Contents")
    let executable = contents.appendingPathComponent("MacOS/Fixture")
    try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
    let info = ["CFBundleName": label ?? name, "CFBundleIdentifier": identifier,
                "CFBundleExecutable": "Fixture", "CFBundlePackageType": packageType]
    try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
    try Data().write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    return bundle
}

private func spin(_ seconds: TimeInterval = 0.1, until done: () -> Bool = { false }) {
    let limit = Date().addingTimeInterval(seconds)
    while !done() && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
}

private func waitFor(_ picker: AppPicker) {
    spin(3) { !picker.loading }
    check(!picker.loading)
}

private func catalog() throws {
    let fm = FileManager.default
    let f = try Fixture()
    let root = f.dir.appendingPathComponent("Applications")
    let cryptex = f.dir.appendingPathComponent("Cryptex")
    let finder = try makeApp(f.dir.appendingPathComponent("CoreServices"), "Finder")
    _ = try makeApp(finder.deletingLastPathComponent(), "Unrelated")
    let safari = try makeApp(cryptex, "Safari")
    let link = root.appendingPathComponent(".Safari.app")
    let first = try makeApp(root, "Café")
    _ = try makeApp(root.appendingPathComponent("Utilities"), "Café")
    let second = try makeApp(root.appendingPathComponent("Utilities"), "Other", label: "Different")
    _ = try makeApp(root.appendingPathComponent("Tools/More"), "Deep")
    _ = try makeApp(first.appendingPathComponent("Contents"), "Nested")
    _ = try makeApp(root, ".Hidden")
    _ = try makeApp(root.appendingPathComponent(".Private"), "HiddenChild")
    let outside = try makeApp(f.dir.appendingPathComponent("ApplicationsMore"), "Other")
    let nestedSystemLink = root.appendingPathComponent("Utilities/.Linked.app")
    try fm.createSymbolicLink(at: nestedSystemLink, withDestinationURL: safari)
    let invalid = root.appendingPathComponent("Invalid.app")
    try fm.createDirectory(at: invalid, withIntermediateDirectories: true)
    for (name, target) in [(".Safari.app", safari), ("Alias.app", first), ("Escape.app", outside),
                           ("Folder", outside.deletingLastPathComponent()), ("Loop", root), ("Bad.app", invalid)] {
        try fm.createSymbolicLink(at: root.appendingPathComponent(name), withDestinationURL: target)
    }
    let aliasRoot = root.appendingPathComponent("Folder")
    let locations = AppCatalog.Locations(roots: [root, cryptex, aliasRoot, f.dir.appendingPathComponent("Missing")],
                                         cryptex: cryptex, finder: finder)
    let source = AppCatalog.Source(discover: locations.scan, validate: AppCatalog.Locations.application)
    let picker = AppPicker(source: source, mode: .add([.app(AppItem(url: first))])) { _ in true }
    waitFor(picker)
    let other = AppItem(url: second)
    check(picker.results.map(\.name) == ["Café", "Café", "Deep", other.name, "Finder", "Safari"]
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    check(picker.results.contains { $0.id == link.path && $0.name == "Safari" })
    picker.query = "Other"
    check(picker.filtered == [other])
    picker.query = " caFe "
    check(picker.filtered.count == 2 && picker.filtered.filter(picker.inFlower).count == 1)
    check(Set(picker.filtered.compactMap(picker.hint)).count == 2)
    check(picker.drop([outside, invalid]) && !picker.drop([outside, invalid, first]))
    check(picker.selected.count == 1 && !picker.drop([URL(string: "https://example.org/a.app")!]))
    check(picker.drop([second]))
    try fm.removeItem(at: second)
    check(!picker.confirm() && picker.selected.map(\.id) == [outside.path])
    check(picker.confirm())
    let empty = AppPicker(source: AppCatalog.Source(discover: { _ in [] }, validate: synthetic.validate),
                          mode: .add([])) { _ in false }
    waitFor(empty)
    check(empty.filtered.isEmpty)
    let renamed = AppItem(url: second, name: "Different")
    let byFile = AppPicker(source: .init(discover: { _ in [renamed] }, validate: synthetic.validate),
                           mode: .target) { _ in false }
    waitFor(byFile)
    byFile.query = "other"
    check(byFile.filtered == [renamed])
    print("PASS Finder label and search by filename even when display and bundle names differ")
    empty.load()
    waitFor(empty)
    check(empty.filtered.isEmpty)
    let system = AppCatalog.Source.installed(includeUser: false)
    let installed = system.discover { false }
    let systemFinder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    check(installed.filter { $0.url.appLocation == systemFinder.appLocation }.count == 1,
          "real Finder appears exactly once")
    let lookalike = try makeApp(root, "Finder", packageType: "FNDR", identifier: "com.apple.finder")
    check(system.validate(lookalike) == nil, "FNDR outside system Finder is rejected")

    let store = f.store()
    store.enterItems()
    let choices = AppCatalog.Source(discover: { _ in installed }, validate: system.validate)
    let add = AppPicker(source: choices, mode: .add(store.items), apply: store.addApps)
    waitFor(add)
    add.query = "Finder"
    let matches = add.filtered.filter { $0.id == systemFinder.path }
    check(matches.count == 1)
    check(!add.drop([lookalike]))
    add.toggle(matches[0])
    check(add.checked(matches[0]) && add.confirm())
    let reopened = f.store()
    check(reopened.currentItems.map(\.appURL) == [a.url, b.url, systemFinder])
    let again = AppPicker(source: choices, mode: .add(reopened.currentItems), apply: reopened.addApps)
    waitFor(again)
    check(again.inFlower(matches[0]) && !again.drop([systemFinder]))
    print("PASS real Finder found once, searched, added as an app and reloaded. Duplicate and FNDR lookalike rejected.")
    let safariURL = URL(fileURLWithPath: "/Applications/Safari.app")
    if fm.fileExists(atPath: safariURL.path) {
        check(installed.filter { $0.url.appLocation == safariURL.appLocation }.count == 1)
        check(installed.contains { $0.id == safariURL.path })
        print("Safari present/pass")
    } else { print("Safari absent") }
    print("PASS search, hints, nested bundles, hidden and invalid apps, exact Finder, symlinks, boundaries, drop and disappear")
}

private let synthetic = AppCatalog.Source(discover: { _ in [a, b, c, d] }, validate: { url in
    [a, b, c, d].first { $0.url == url }
})

private func lifetime() {
    let stalled = DispatchSemaphore(value: 0), entered = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    let catalog = AppCatalog()
    var published: [AppItem] = []
    catalog.load({ _ in
        entered.signal()
        _ = stalled.wait(timeout: .now() + 5)
        finished.signal()
        return [a]
    }) { items, _ in published += items }
    check(entered.wait(timeout: .now() + 2) == .success)
    var event = false
    DispatchQueue.main.async { event = true }
    var picker: AppPicker? = AppPicker(source: synthetic, mode: .add([])) { _ in false }
    weak var retired = picker
    picker?.query = "C"
    spin(2) { event && picker?.loading == false }
    check(event && picker?.filtered == [c])
    picker?.cancel()
    picker = nil
    check(retired == nil)
    catalog.cancel()
    catalog.load({ _ in [b] }) { items, _ in published += items }
    spin(2) { !published.isEmpty }
    check(published == [b])
    stalled.signal()
    check(finished.wait(timeout: .now() + 2) == .success)
    spin()
    check(published == [b])

    final class Barrier {
        let lock = NSLock()
        let release = DispatchSemaphore(value: 0)
        var active = 0, peak = 0
        func scan(_ cancelled: () -> Bool) -> [AppItem] {
            lock.lock()
            active += 1
            peak = max(peak, active)
            lock.unlock()
            _ = release.wait(timeout: .now() + 3)
            lock.lock()
            active -= 1
            lock.unlock()
            return [a]
        }
    }
    let barrier = Barrier()
    let source = AppCatalog.Source(discover: barrier.scan, validate: synthetic.validate)
    var calls = 0
    for n in 0..<30 {
        picker = AppPicker(source: source, mode: .add([])) { _ in calls += 1; return true }
        picker?.query = "\(n)"
        spin(0.005)
        picker?.cancel()
        retired = picker
        picker = nil
        check(retired == nil)
    }
    for _ in 0..<30 { barrier.release.signal() }
    spin()
    barrier.lock.lock()
    check(barrier.peak == 2 && barrier.active == 0 && calls == 0)
    barrier.lock.unlock()
    print("PASS main-loop event and search while stalled, B then late A, rapid dismissal × 30, maximum 2, no retained picker")
}

private func selection() throws {
    let f = try Fixture()
    f.dock = [d]
    let s = f.store()
    s.enterItems()
    var commits = 0
    s.beforeReplace = { commits += 1 }
    func choose() -> AppPicker {
        let picker = AppPicker(source: synthetic, mode: .add(s.items), apply: s.addApps)
        waitFor(picker)
        return picker
    }
    let cancel = choose()
    cancel.toggle(a)
    cancel.cancel()
    check(!cancel.confirm() && commits == 0 && s.followsDock)
    let picker = choose()
    picker.query = "A"
    picker.move(1)
    picker.toggleCursor()
    picker.query = "B"
    picker.toggleCursor()
    picker.query = ""
    check(picker.selected == [a, b])
    picker.toggle(a)
    picker.toggle(a)
    picker.query = "missing"
    check(picker.filtered.isEmpty && picker.selected == [b, a])
    check(picker.confirm() && !picker.confirm() && commits == 1 && names(s.items) == ["D", "B", "A"])
    let again = choose()
    again.toggle(a)
    check(again.selected.isEmpty && again.inFlower(a))
    again.cancel()
    var target: AppItem?
    let link = AppPicker(source: synthetic, mode: .target) { target = $0.first; return true }
    waitFor(link)
    link.toggle(b)
    link.toggle(a)
    check(link.selected == [a] && link.confirm() && target == a && commits == 1)
    for command in commands {
        check(s.saveCommand(command))
        var updated = command
        updated.name = "Revised"
        if case .openURL(let url, _) = command.action { updated.action = .openURL(url: url, inApp: target) }
        let last = s.items.count - 1
        check(s.saveCommand(updated, replacing: .init(index: last, item: command)) && s.items.last == updated)
        check(s.move(.init(index: last, item: updated), to: 0) && s.items.first == updated)
        let moved = ItemPosition(index: 0, item: updated)
        check(s.remove(moved) && !s.remove(moved))
    }
    check(f.store().items == s.items)
    for kind in ScriptKind.allCases {
        let (original, edited) = scriptVariants(kind)
        let file = try Fixture(Old(customItems: [original]))
        let list = file.store()
        let prior = ItemPosition(index: 0, item: original)
        check(list.saveCommand(edited, replacing: prior))
        let reopened = file.store()
        check(reopened.items == [edited] && scriptBytes(reopened.items.first) == [0x65, 0xcc, 0x81])
        let bytes = try file.bytes()
        check(!reopened.remove(prior) && !reopened.saveCommand(original, replacing: prior))
        check(try file.bytes() == bytes)
    }
    print("PASS byte-only edits persist across reload and stale script actions are refused, both interpreters")
    print("PASS staged order across filters, deselect, cancel, no match, single batch, existing link target, command edits and move/remove")
}
private func systemApp(_ name: String) -> AppItem {
    let path = name == "Safari" ? "/Applications" : "/System/Applications"
    return AppItem(url: URL(fileURLWithPath: "\(path)/\(name).app"), name: name)
}
private let sample = ["Safari", "Messages", "Mail", "Notes", "Music", "Maps"].map(systemApp)
private let choices = (["Books", "Calculator", "Clock", "Contacts", "FaceTime", "Freeform"].map(systemApp)
                       + sample).sorted(by: AppCatalog.ordered)

private final class Effects {
    var trusted = false, previews = false, completed = false, login = true
    var accessClicks = 0, recordingClicks = 0, relaunches = 0, quits = 0
    var actions: SettingsActions {
        SettingsActions(
            trusted: { self.trusted }, previews: { self.previews },
            openAccessibility: { self.accessClicks += 1 }, openRecording: { self.recordingClicks += 1 },
            relaunch: { self.relaunches += 1 }, completed: { self.completed },
            complete: { self.completed = true }, loginEnabled: { self.login }, setLogin: { self.login = $0 },
            quit: { self.quits += 1 }, logo: NSImage(contentsOfFile: "Resources/AppIcon.icns")!,
            catalog: .init(discover: { _ in choices }, validate: { url in choices.first { $0.url == url } }))
    }
}

private func settings(_ presenter: SettingsPresenter) -> NSWindow {
    let menu = presenter.menu
    presenter.menuNeedsUpdate(menu)
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Settings…"))
    spin()
    check(presenter.window?.isVisible == true)
    return presenter.window!
}

private func controls() throws {
    let f = try Fixture()
    let effects = Effects()
    let s = f.store()
    let presenter = SettingsPresenter(store: s, actions: effects.actions)
    let win = settings(presenter)
    let model = presenter.model
    let menu = presenter.menu
    check(menu.item(withTitle: "Settings…")?.keyEquivalent == ",")
    check(menu.item(withTitle: "Quit Flower")?.keyEquivalent == "q")
    check(model.login)
    model.changeLogin(false)
    check(!effects.login && !model.login)
    let permissions = model.permissions
    let access = menu.indexOfItem(withTitle: "Enable Accessibility…")
    for ax in [false, true] {
        for preview in [false, true] {
            effects.trusted = ax
            effects.previews = preview
            presenter.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
            presenter.menuNeedsUpdate(menu)
            check(permissions.accessibility == ax && permissions.previews == preview)
            check(menu.item(at: access)?.isHidden == ax)
            if !ax { menu.performActionForItem(at: access) }
            if !preview { permissions.openRecording() }
            check(permissions.accessibility == ax && permissions.previews == preview)
        }
    }
    check(effects.accessClicks == 2 && effects.recordingClicks == 2 && permissions.visitedRecording)
    permissions.actions.relaunch()
    check(effects.relaunches == 1)
    effects.trusted = false
    let onboarding = presenter.onboarding
    onboarding.show()
    check(!onboarding.hasCompleted && !onboarding.model.accessibility)
    onboarding.model.openAccessibility()
    check(!onboarding.model.accessibility)
    effects.trusted = true
    spin(2) { onboarding.model.accessibility }
    check(onboarding.model.accessibility)
    onboarding.finish()
    check(onboarding.hasCompleted && onboarding.window == nil)
    presenter.prompt.show()
    check(presenter.prompt.window?.isVisible == true)
    presenter.prompt.dismiss()
    check(presenter.prompt.window == nil)
    let recorder = model.recorder
    recorder.start()
    recorder.receive(.mouse(button: 0))
    recorder.receive(.mouse(button: 1))
    check(recorder.recording && recorder.rejection != nil && recorder.pending == nil)
    recorder.receive(.keyboard(keyCode: 53, modifiers: 0))
    check(!recorder.recording && recorder.pending == nil)
    recorder.start()
    recorder.receive(binding)
    check(s.trigger == .default && recorder.pending == binding)
    recorder.confirm(in: s)
    check(f.store().trigger == binding && recorder.pending == nil)
    for theme in FlowerTheme.all {
        s.setTheme(theme)
        check(f.store().theme == theme)
    }
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Quit Flower"))
    check(effects.quits == 1)
    win.close()
    print("PASS four grant combinations, menu actions and keys, return refresh, startup, one-second poll, Done, dismissal, relaunch, recorder and all themes")
}

private let images = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent(".build-bin/settings/captures")

private func capture(_ window: NSWindow, _ name: String, frame: Bool = false) throws {
    let view = frame ? window.contentView!.superview! : window.contentView!
    view.layoutSubtreeIfNeeded()
    let rect = view.bounds
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width), pixelsHigh: Int(rect.height),
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    view.cacheDisplay(in: rect, to: bitmap)
    let opaque = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: bitmap.pixelsWide,
                                  pixelsHigh: bitmap.pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                  bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: opaque)
    window.effectiveAppearance.performAsCurrentDrawingAppearance {
        NSColor.windowBackgroundColor.setFill()
        rect.fill()
        bitmap.draw(in: rect, from: rect, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
    }
    NSGraphicsContext.restoreGraphicsState()
    let data = opaque.representation(using: .png, properties: [:])!
    check(data.count > 1000)
    try data.write(to: images.appendingPathComponent(name + ".png"))
    print("Capture \(name) \(Int(rect.width))×\(Int(rect.height))")
}

private func captureMenu(_ presenter: SettingsPresenter, _ name: String) throws {
    let win = presenter.window!
    let menu = presenter.menu
    // AppKit can end tracking before the capture timer fires. Only retry that interruption.
    for attempt in 1...3 {
        let current = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        var inspected = false, captured = false
        let timer = Timer(timeInterval: 0.25, repeats: false) { _ in
            inspected = true
            defer { presenter.menu.cancelTracking() }
            if let overlay = NSApp.windows.first(where: {
                !current.contains(ObjectIdentifier($0)) && $0.isVisible && $0.contentView != nil
            }) {
                do {
                    try capture(overlay, name)
                    captured = true
                } catch { print("Menu capture failed") }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        menu.popUp(positioning: nil, at: NSPoint(x: 310, y: 340), in: win.contentView)
        timer.invalidate()
        if inspected {
            check(captured, "native menu visible")
            return
        }
        print("Menu tracking interrupted before capture", name, attempt)
        spin(0.25)
    }
    check(false, "menu tracking interrupted")
}

private func findSearch(_ view: NSView) -> NSSearchField? {
    if let field = view as? NSSearchField { return field }
    for child in view.subviews {
        if let field = findSearch(child) { return field }
    }
    return nil
}

private func conflictingSelection() throws {
    var (second, revised) = scriptVariants(.shell)
    second.id = commands[0].id
    revised.id = second.id
    let fixture = try Fixture(Old(customItems: [commands[0], second, commands[2]]))
    let host = SettingsPresenter(store: fixture.store(), actions: Effects().actions)
    let win = settings(host)
    defer { win.close() }
    host.model.select(.items)
    spin(1) { host.model.table?.numberOfRows == 3 }
    guard let table = host.model.table else { check(false, "command table"); return }
    // Call just this fixture table's responder. Never post a system event.
    func press(_ code: UInt16, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                    timestamp: 0, windowNumber: win.windowNumber, context: nil,
                                    characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        table.keyDown(with: event)
    }
    let prior = table.view(atColumn: 0, row: 1, makeIfNecessary: true)
    check(prior != nil)
    check(host.model.store.saveCommand(revised, replacing: .init(index: 1, item: second)))
    spin(2) {
        guard let updated = table.view(atColumn: 0, row: 1, makeIfNecessary: false) else { return false }
        return updated !== prior
    }
    table.selectRowIndexes([1], byExtendingSelection: false)
    press(125, flags: .option)
    spin(1) { table.selectedRow == 2 }
    check(fixture.store().currentItems == [commands[0], commands[2], revised], "move updated script")
    check(table.selectedRow == 2, "moved script selected")
    check(scriptBytes(fixture.store().items.last) == [0x65, 0xcc, 0x81])
    press(51)
    spin(1) { table.numberOfRows == 2 }
    check(table.selectedRow == -1 && fixture.store().currentItems == [commands[0], commands[2]])
    print("PASS same-ID command stays selected after keyboard move, Delete removes only the moved command")
}

private func ui() throws {
    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    try conflictingSelection()
    try recoveredEditor()
    let f = try Fixture()
    f.dock = sample
    let effects = Effects()
    let s = f.store()
    let presenter = SettingsPresenter(store: s, actions: effects.actions)
    let model = presenter.model
    let win = settings(presenter)
    check(settings(presenter) === win)
    print("Window minimum", win.minSize, "actual", win.contentView!.bounds.size)
    check(win.minSize == NSSize(width: 720, height: 510))
    model.select(.items)
    check(s.items.count == 6)
    let shown = s.items
    model.dragging = true
    f.dock = [d]
    model.refresh()
    check(s.items == shown)
    model.dragging = false
    model.addApps()
    model.refresh()
    check(s.items == shown)
    model.dismissPicker()
    model.sheet = .command(nil)
    model.refresh()
    check(s.items == shown)
    model.sheet = nil
    f.dock = sample
    check(s.move(.init(index: 0, item: s.items[0]), to: 1))
    model.addApps()
    let picker = model.picker!
    waitFor(picker)
    picker.toggle(sample[0])
    check(picker.selected.isEmpty)
    picker.toggle(choices[0])
    picker.toggle(choices[1])
    check(picker.confirm())
    model.dismissPicker()
    check(Array(s.items.suffix(2)).map(\.name) == Array(choices.prefix(2)).map(\.name))
    check(!s.addApps([choices[1]]))
    check(s.saveCommand(commands[0]))
    var edited = commands[0]
    let target = AppPicker(source: model.actions.catalog, mode: .target) { selection in
        edited.action = .openURL(url: URL(string: "https://example.org")!, inApp: selection.first)
        return true
    }
    waitFor(target)
    target.toggle(sample[0])
    check(target.confirm() && s.items.last == commands[0])
    check(s.saveCommand(edited, replacing: .init(index: s.items.count - 1, item: commands[0])) && s.items.last == edited)
    model.addApps()
    waitFor(model.picker!)
    model.picker?.toggle(choices[2])
    model.dismissPicker()
    check(!s.items.contains { $0.appURL == choices[2].url })
    clearItems(s)
    win.close()
    let restored = SettingsPresenter(store: f.store(), actions: effects.actions)
    let reopened = settings(restored)
    restored.model.select(.items)
    check(restored.model.store.items.isEmpty && restored.model.store.currentItems.isEmpty)
    check(restored.model.store.copyFromDock())
    check(restored.model.store.currentItems.map(\.name) == sample.map(\.name))
    reopened.close()
    print("PASS menu twice, one window, move, multi-add, duplicate, target, cancel, clear, reopen, copy and provider order")
    for dark in [false, true] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let appearance = dark ? "dark" : "light"
        for width in [720, 900] {
            let fixture = try Fixture()
            fixture.dock = sample
            let system = Effects()
            system.trusted = width == 720
            system.previews = width == 900
            let host = SettingsPresenter(store: fixture.store(), actions: system.actions)
            let window = settings(host)
            let size = NSSize(width: width, height: width == 720 ? 510 : 650)
            window.setContentSize(size)
            let prefix = "\(appearance)-\(width)-"
            let state = host.model
            let store = state.store
            func shot(_ name: String) throws {
                spin(0.16)
                check(window.contentView!.bounds.size == size, "settings size")
                try capture(window, prefix + name, frame: true)
            }
            if width == 900 { store.setTrigger(.keyboard(keyCode: 65534, modifiers: Trigger.modifierMask)) }
            state.select(.general)
            try shot("general")
            state.select(.theme)
            try shot("theme")
            state.select(.items)
            try shot("items")
            state.addApps()
            waitFor(state.picker!)
            state.picker!.toggle(choices[0])
            state.picker!.toggle(choices[2])
            spin(0.45)
            guard let popover = NSApp.windows.first(where: {
                $0.isVisible && $0.contentView.flatMap(findSearch) != nil
            }), let search = findSearch(popover.contentView!) else {
                check(false, "picker visible")
                return
            }
            check(search.currentEditor() != nil && search.accessibilityLabel() == "Search apps", "picker focus")
            check(window.frame.intersects(popover.frame), "picker anchored")
            try capture(popover, prefix + "picker")
            state.dismissPicker()
            spin(0.3)
            let long = AppItem(url: choices[0].url, name: String(repeating: "Very long application name ", count: 6))
            check(store.addApps([long]) && store.move(.init(index: store.items.count - 1, item: store.items.last!), to: 0))
            check(store.saveCommand(commands[0]) && store.move(.init(index: store.items.count - 1, item: commands[0]), to: 1))
            try shot("long")
            clearItems(store)
            try shot("empty")
            if width == 720 {
                system.trusted = dark
                system.previews = false
                host.onboarding.show()
                spin(0.2)
                try capture(host.onboarding.window!, appearance + "-setup", frame: true)
                host.onboarding.finish()
                host.prompt.show()
                spin(0.2)
                try capture(host.prompt.window!, appearance + "-restore", frame: true)
                host.prompt.dismiss()
                try captureMenu(host, appearance + "-menu")
                state.select(.general)
                state.permissions.openRecording()
                state.recorder.start()
                state.recorder.receive(binding)
                try shot("confirm")
                state.recorder.cancel()
                state.select(.items)
                check(store.saveCommand(commands[0]))
                state.editCommand(.init(index: 0, item: commands[0]))
                spin(0.45)
                guard let command = window.attachedSheet else { check(false, "command sheet"); return }
                try capture(command, appearance + "-command")
                state.sheet = nil
                spin(0.4)
                try Old(sourceMode: "dock", customItems: commands).data().write(to: fixture.file)
                store.reload()
                state.refresh()
                let before = try fixture.bytes()
                state.sheet = .saved
                spin(0.45)
                guard let review = window.attachedSheet else { check(false, "saved sheet"); return }
                try capture(review, appearance + "-saved")
                state.sheet = nil
                spin(0.4)
                check(try fixture.bytes() == before && store.savedItems == commands && store.followsDock)
                try Data([0xff]).write(to: fixture.file)
                store.reload()
                try shot("recovery")
            }
            window.close()
        }
    }
    print("PASS native views and fake actions only. Live store guarded, file paths confined, no AppDelegate, Dock, tap or external actions.")
}

private func recoveredEditor() throws {
    let (prior, revised) = scriptVariants(.shell)
    let fixture = try Fixture(Old(customItems: [prior]))
    let host = SettingsPresenter(store: fixture.store(), actions: Effects().actions)
    let window = settings(host)
    defer { window.close() }
    let model = host.model
    model.select(.items)
    model.editCommand(.init(index: 0, item: prior))
    spin(0.45)
    check(window.attachedSheet != nil)
    model.store.beforeReplace = { throw Fault.injected }
    check(model.submitCommand(revised))
    model.sheet = nil
    spin(0.45)
    check(window.attachedSheet == nil)
    let newer = try Old(customItems: [prior], themeID: "rose").data()
    try newer.write(to: fixture.file, options: .atomic)
    model.store.beforeReplace = {}
    model.retrySave()
    func hasDraft(_ view: NSView) -> Bool {
        if let field = view as? NSTextView, field.isSelectable, !field.isFieldEditor,
           field.string.utf8.elementsEqual([0x65, 0xcc, 0x81]) { return true }
        return view.subviews.contains(where: hasDraft)
    }
    spin(2) { window.attachedSheet?.contentView.map(hasDraft) == true }
    check(window.attachedSheet?.contentView.map(hasDraft) == true, "selectable exact retry draft")
    model.sheet = nil
    spin(0.45)
    check(try window.attachedSheet == nil && fixture.bytes() == newer)
    print("PASS retry returns exact script bytes in a selectable native editor, newer settings unchanged")
}

private func interactive() throws {
    let fixture = try Fixture()
    fixture.dock = sample
    let effects = Effects()
    let store = fixture.store()
    let presenter = SettingsPresenter(store: store, actions: effects.actions)
    let win = settings(presenter)
    let state = presenter.model
    state.select(.items)
    let root = fixture.dir
    setbuf(stdout, nil)
    var lastEvent = Date()
    var subscriptions = Set<AnyCancellable>()
    store.$items.sink { list in
        print("Fixture order", names(list).joined(separator: ", "))
        if FileManager.default.fileExists(atPath: root.appendingPathComponent("config.json").path) {
            print("Reopened file", names(fixture.store().currentItems).joined(separator: ", "))
        }
    }.store(in: &subscriptions)
    state.$picker.sink { picker in
        if let picker {
            print("Picker opened")
            picker.$selected.sink { print("Staged", $0.map(\.name).joined(separator: ", ")) }.store(in: &subscriptions)
        } else { print("Picker dismissed") }
    }.store(in: &subscriptions)
    let observer = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseUp]) { event in
        lastEvent = Date()
        if event.type == .keyDown {
            let focus = event.window?.firstResponder
            print("Keyboard focus", focus is NSTableView ? "items" : focus is NSTextView ? "text" : "control")
        }
        return event
    }
    let timeout = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
        if !win.isVisible || Date().timeIntervalSince(lastEvent) > 300 {
            NSApp.stop(nil)
            if let wake = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                             timestamp: 0, windowNumber: 0, context: nil,
                                             subtype: 0, data1: 0, data2: 0) {
                NSApp.postEvent(wake, atStart: false)
            }
        }
    }
    print("Interactive fixture ready", NSRunningApplication.current.bundleIdentifier ?? "no bundle")
    fflush(stdout)
    NSApp.run()
    timeout.invalidate()
    if let observer { NSEvent.removeMonitor(observer) }
    subscriptions.removeAll()
    print("Interactive fixture closed")
}
