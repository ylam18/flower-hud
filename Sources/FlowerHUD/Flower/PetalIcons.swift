import AppKit

/// Overlay-only icon preparation. Dock entries receive new IDs every read, so
/// the cache key is the bitmap source. Symbol overrides always take precedence.
final class PetalIcons {
    struct Version: Equatable {
        let file: UInt64
        let modified: Date?
    }
    private struct Entry {
        let version: Version?
        let image: NSImage
    }
    private let version: (String) -> Version?
    private let lookup: (String) -> NSImage
    private let worker = DispatchQueue(label: "Flower.icons", qos: .userInitiated)
    private var cache: [String: Entry] = [:]
    private var loading = false
    private var next: (() -> Void)?
    static let capacity = 64

    init(version: @escaping (String) -> Version? = { path in
        guard let values = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return Version(file: (values[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0,
                       modified: values[.modificationDate] as? Date)
    }, lookup: @escaping (String) -> NSImage = { NSWorkspace.shared.icon(forFile: $0) }) {
        self.version = version
        self.lookup = lookup
    }

    private func path(for item: PetalItem) -> String? {
        if let symbol = item.symbolName, !symbol.isEmpty { return nil }
        switch item.action {
        case .launchApp(let app): return app.url.path
        case .openURL(_, let app): return app?.url.path
        case .openPath(let url): return url.path
        default: return nil
        }
    }

    /// Synchronous, memory-only path for the first frame.
    func icons(for items: [PetalItem]) -> [PetalIcon] {
        items.map { item in
            guard let path = path(for: item) else { return item.iconKind }
            if let hit = cache[path] { return .image(hit.image) }
            return .symbol(item.appURL == nil ? "doc" : "app")
        }
    }

    /// Validate file identity off the input path, including replacement at the
    /// same path and a formerly missing item becoming available. One batch at a time.
    func prepare(_ items: [PetalItem], ready: @escaping ([PetalIcon]) -> Void) {
        guard !loading else {
            next = { [weak self] in self?.prepare(items, ready: ready) }
            return
        }
        loading = true
        let paths = Set(items.compactMap(path))
        worker.async { [cache, version, lookup, weak self] in
            var loaded = [String: Entry]()
            for path in paths {
                let current = version(path)
                if let entry = cache[path], entry.version == current { continue }
                loaded[path] = Entry(version: current, image: lookup(path))
            }
            let additions = loaded
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.cache.merge(additions) { _, new in new }
                let result = self.icons(for: items)
                if self.cache.count > Self.capacity {
                    self.cache = self.cache.filter { paths.contains($0.key) }
                    while self.cache.count > Self.capacity { self.cache.remove(at: self.cache.startIndex) }
                }
                self.loading = false
                let pending = self.next
                self.next = nil
                if let pending { pending() } else { ready(result) }
            }
        }
    }
}
