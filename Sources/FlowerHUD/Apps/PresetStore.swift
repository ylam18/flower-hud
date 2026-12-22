import AppKit
import Combine

/// The source is a compatibility detail of the on-disk format. Only an edit
/// switches a live list to a saved one.
private enum SourceMode: String, Codable { case dock, custom }

extension PetalItem {
    /// Swift considers canonically equivalent strings equal. A script can depend on the exact bytes.
    static func sameStoredValue(_ lhs: Self, _ rhs: Self) -> Bool {
        guard lhs == rhs else { return false }
        if case .runScript(_, let a) = lhs.action, case .runScript(_, let b) = rhs.action {
            return a.utf8.elementsEqual(b.utf8)
        }
        return true
    }
}

/// Older presets can contain distinct commands with the same UUID.
struct ItemPosition {
    let index: Int
    let item: PetalItem

    func matches(_ items: [PetalItem]) -> Bool {
        items.indices.contains(index) && PetalItem.sameStoredValue(items[index], item)
    }
}

final class PresetStore: ObservableObject {
    #if FLOWER_SETTINGS_TEST
    static var shared: PresetStore { fatalError("Live store in settings fixture") }
    static var fixtureRoot: URL!
    var beforeRead: () throws -> Void = {}
    var beforeReplace: () throws -> Void = {}
    var duringCopy: (Int32) throws -> Void = { _ in }
    var newID: () -> UUID = UUID.init
    #else
    static let shared: PresetStore = {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return PresetStore(directory: root.appendingPathComponent("FlowerHUD"), dock: DockReader.read)
    }()
    #endif

    enum Problem {
        case unreadable, malformed, write, changed
        var message: String {
            switch self {
            case .unreadable: return "Can’t read settings. Check file access and retry."
            case .malformed: return "Flower can’t read the saved format. Editing is paused."
            case .write: return "Couldn’t save. Check disk space and file access, then retry."
            case .changed: return "Settings changed elsewhere. Reload before editing."
            }
        }
    }

    @Published private(set) var trigger = Trigger.default
    @Published private(set) var themeID = FlowerTheme.default.id
    @Published private(set) var items: [PetalItem] = []
    @Published private(set) var problem: Problem?
    var theme: FlowerTheme { FlowerTheme.theme(id: themeID) }
    var followsDock: Bool { config.sourceMode == .dock || config.awaitingDock }
    var savedItems: [PetalItem] { config.inactive }
    var canStartOver: Bool { badInput != nil }
    var hasPendingChange: Bool { pending != nil }

    // Keep the ring provider independent of settings presentation and discovery.
    var currentItems: [PetalItem] {
        config.sourceMode == .dock ? dock().map(PetalItem.app) : config.customItems
    }

    private struct Config: Codable {
        var trigger = Trigger.default
        var sourceMode = SourceMode.dock
        var customItems: [PetalItem] = []
        var themeID = FlowerTheme.default.id
        var inactive: [PetalItem] = []
        var version: Int?
        var recoveryID: UUID?
        var awaitingDock = false

        private enum Legacy: CodingKey { case customApps }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            trigger = try c.decode(Trigger.self, forKey: .trigger)
            sourceMode = try c.decode(SourceMode.self, forKey: .sourceMode)
            themeID = try c.decodeIfPresent(String.self, forKey: .themeID) ?? FlowerTheme.default.id
            if c.contains(.version) {
                version = try c.decode(Int.self, forKey: .version)
                guard version == 1 else { throw Failure.invalid }
                recoveryID = try c.decodeIfPresent(UUID.self, forKey: .recoveryID)
                customItems = try c.decode([PetalItem].self, forKey: .customItems)
                inactive = try c.decode([PetalItem].self, forKey: .inactive)
                awaitingDock = try c.decode(Bool.self, forKey: .awaitingDock)
                guard !awaitingDock || (sourceMode == .custom && customItems.isEmpty),
                      sourceMode != .dock || customItems.isEmpty else { throw Failure.invalid }
            } else {
                if let items = try c.decodeIfPresent([PetalItem].self, forKey: .customItems) {
                    customItems = items
                } else {
                    let legacy = try decoder.container(keyedBy: Legacy.self)
                    customItems = try legacy.decodeIfPresent([AppItem].self, forKey: .customApps)?
                        .map(PetalItem.app) ?? []
                }
                if sourceMode == .dock {
                    inactive = customItems
                    customItems = []
                } else {
                    awaitingDock = customItems.isEmpty
                }
            }
        }
    }

    private let directory: URL
    private let dock: () -> [AppItem]
    private var config = Config()
    private var original: Data?
    private var badInput: Data?
    private var pending: (value: Config, command: PetalItem?)?
    private var file: URL { directory.appendingPathComponent("config.json") }

    init(directory: URL, dock: @escaping () -> [AppItem]) {
        self.directory = directory
        self.dock = dock
        reload()
    }

    func reload() {
        pending = nil
        badInput = nil
        do {
            let data = try read(file)
            let loaded: Config
            if let data {
                do {
                    loaded = try JSONDecoder().decode(Config.self, from: data)
                } catch {
                    badInput = data
                    problem = .malformed
                    return
                }
            } else {
                loaded = Config()
            }
            publish(loaded, bytes: data)
        } catch {
            problem = .unreadable
        }
    }

    private func publish(_ value: Config, bytes: Data?) {
        original = bytes
        config = value
        pending = nil
        badInput = nil
        problem = nil
        if themeID != value.themeID { themeID = value.themeID }
        if trigger != value.trigger { trigger = value.trigger }
        // A preference-only save leaves the displayed Dock snapshot alone.
        if value.sourceMode == .custom { items = value.customItems }
    }

    /// A conflict reloads the newer file. Return only the displaced draft for recovery.
    func retry() -> PetalItem? {
        guard let pending else {
            reload()
            return nil
        }
        let saved = save(pending.value, command: pending.command)
        return saved || hasPendingChange ? nil : pending.command
    }

    func startOver(confirmed: Bool) {
        guard confirmed, badInput != nil else { return }
        save(Config(), resetting: true)
    }

    func setTrigger(_ trigger: Trigger) {
        guard problem == nil, trigger != self.trigger else { return }
        var next = config
        next.trigger = trigger
        save(next)
    }

    func setTheme(_ theme: FlowerTheme) {
        guard problem == nil, theme.id != themeID else { return }
        var next = config
        next.themeID = theme.id
        save(next)
    }

    /// Call on entry or return, never in the middle of a drag, picker or sheet.
    func enterItems() {
        guard problem == nil, followsDock else { return }
        let apps = dock()
        if config.awaitingDock && !apps.isEmpty {
            var next = config
            next.awaitingDock = false
            next.sourceMode = .dock
            guard save(next) else { return }
        }
        if items.compactMap(\.plainApp) != apps || items.count != apps.count {
            items = apps.map(PetalItem.app)
        }
    }

    @discardableResult
    func copyFromDock() -> Bool {
        guard items.isEmpty, !followsDock else { return false }
        return commitItems(dock().map(PetalItem.app))
    }

    @discardableResult
    func move(_ from: ItemPosition, to index: Int) -> Bool {
        guard from.matches(items), items.indices.contains(index), index != from.index else { return false }
        var next = items
        next.insert(next.remove(at: from.index), at: index)
        return commitItems(next)
    }

    @discardableResult
    func remove(_ row: ItemPosition) -> Bool {
        guard row.matches(items) else { return false }
        var next = items
        next.remove(at: row.index)
        return commitItems(next)
    }

    @discardableResult
    func addApps(_ apps: [AppItem]) -> Bool {
        var seen = Set(items.compactMap { $0.appURL?.appLocation })
        let additions = apps.filter { seen.insert($0.url.appLocation).inserted }
        return commitItems(items + additions.map(PetalItem.app))
    }

    @discardableResult
    func saveCommand(_ item: PetalItem, replacing row: ItemPosition? = nil) -> Bool {
        guard problem == nil, item.isCommand else { return false }
        var next = items
        if let row {
            guard row.matches(items), row.item.isCommand, row.item.id == item.id else { return false }
            if PetalItem.sameStoredValue(row.item, item) { return true }
            next[row.index] = item
        } else {
            guard !items.contains(where: { $0.id == item.id }) else { return false }
            next.append(item)
        }
        return commitItems(next, command: item)
    }

    /// Already imported identities retire, conflicting payloads wait for review.
    @discardableResult
    func importSaved() -> Bool {
        guard !savedItems.isEmpty else { return false }
        var next = items
        var seen = Set(items.compactMap { $0.appURL?.appLocation })
        var conflicts: [PetalItem] = []
        for item in savedItems {
            if let url = item.appURL, seen.contains(url.appLocation) { continue }
            if let match = next.first(where: { $0.id == item.id }) {
                if !PetalItem.sameStoredValue(match, item) { conflicts.append(item) }
                continue
            }
            next.append(item)
            if let url = item.appURL { seen.insert(url.appLocation) }
        }
        return commitItems(next, inactive: conflicts)
    }

    private func commitItems(_ next: [PetalItem], inactive: [PetalItem]? = nil, command: PetalItem? = nil) -> Bool {
        guard problem == nil else { return false }
        var value = config
        if let inactive { value.inactive = inactive }
        if !next.elementsEqual(items, by: PetalItem.sameStoredValue) {
            value.customItems = next
            value.sourceMode = .custom
            value.awaitingDock = false
        } else if value.inactive.elementsEqual(config.inactive, by: PetalItem.sameStoredValue) {
            return false
        }
        return save(value, command: command)
    }

    // MARK: - File boundary

    private enum Failure: Error { case invalid, io, changed }

    private func read(_ url: URL, privateCopy: Bool = false) throws -> Data? {
        #if FLOWER_SETTINGS_TEST
        precondition(directory.resolvingSymlinksInPath().deletingLastPathComponent().path == Self.fixtureRoot.path)
        precondition(url.deletingLastPathComponent().path == directory.path)
        if url == file { try beforeRead() }
        #endif
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw Failure.io
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var state = stat()
        guard fstat(fd, &state) == 0, state.st_mode & S_IFMT == S_IFREG,
              !privateCopy || (state.st_mode & 0o777 == 0o600 && state.st_uid == geteuid()
                               && state.st_nlink == 1) else { throw Failure.io }
        let data = try handle.readToEnd() ?? Data()
        guard state.st_size == data.count else { throw Failure.io }
        return data
    }

    private func preserveOriginal(_ bytes: Data, resetting: Bool) throws -> (UUID, URL) {
        let prefix = resetting ? "reset" : "upgrade"
        for _ in 0..<16 {
            #if FLOWER_SETTINGS_TEST
            let id = newID()
            #else
            let id = UUID()
            #endif
            let url = directory.appendingPathComponent("\(prefix)-\(id.uuidString).json")
            let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            if fd < 0 {
                if errno == EEXIST { continue }
                throw Failure.io
            }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            #if FLOWER_SETTINGS_TEST
            try duringCopy(fd)
            #endif
            try handle.write(contentsOf: bytes)
            try handle.synchronize()
            guard try read(url, privateCopy: true) == bytes else { throw Failure.io }
            return (id, url)
        }
        throw Failure.io
    }

    @discardableResult
    private func save(_ candidate: Config, command: PetalItem? = nil, resetting: Bool = false) -> Bool {
        var value = candidate
        let expected = resetting ? badInput : original
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard try read(file) == expected else { throw Failure.changed }
            var copy: URL?
            if let expected, value.version == nil {
                let (id, url) = try preserveOriginal(expected, resetting: resetting)
                if !resetting { value.recoveryID = id }
                copy = url
            }
            value.version = 1
            let data = try JSONEncoder().encode(value)
            #if FLOWER_SETTINGS_TEST
            try beforeReplace()
            #endif
            if let copy, try read(copy, privateCopy: true) != expected { throw Failure.io }
            guard try read(file) == expected else { throw Failure.changed }
            try data.write(to: file, options: .atomic)
            publish(value, bytes: data)
            return true
        } catch Failure.changed {
            reload()
            if problem == nil { problem = .changed }
        } catch {
            pending = resetting ? nil : (candidate, command)
            problem = .write
        }
        return false
    }
}

private extension PetalItem {
    var plainApp: AppItem? {
        if case .launchApp(let app) = action { return app }
        return nil
    }
}

extension URL {
    var appLocation: String { standardizedFileURL.resolvingSymlinksInPath().path }
}
