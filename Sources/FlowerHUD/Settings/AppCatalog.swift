import AppKit

/// Only the picker owns a catalog. The queue is shared so a slow filesystem
/// cannot fan out unbounded scans as popovers are opened and dismissed.
final class AppCatalog {
    private static let finderPath = "/System/Library/CoreServices/Finder.app"

    typealias Discover = (_ cancelled: () -> Bool) -> [AppItem]
    struct Source {
        let discover: Discover
        let validate: (URL) -> AppItem?

        static func installed(includeUser: Bool) -> Self {
            var roots = ["/Applications", "/System/Applications"].map { URL(fileURLWithPath: $0) }
            if includeUser {
                roots.append(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"))
            }
            let locations = Locations(roots: roots,
                                      cryptex: URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications"),
                                      finder: URL(fileURLWithPath: finderPath))
            return Source(discover: locations.scan, validate: Locations.application)
        }
    }

    struct Locations {
        let roots: [URL]
        let cryptex: URL
        let finder: URL

        private static let metadata: Set<URLResourceKey> = [
            .isHiddenKey, .isSymbolicLinkKey, .isDirectoryKey, .isPackageKey, .isAliasFileKey
        ]

        static func application(at url: URL) -> AppItem? {
            guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
                  url.pathExtension.lowercased() == "app" else { return nil }
            let resolved = url.resolvingSymlinksInPath()
            guard resolved.pathExtension.lowercased() == "app",
                  let bundle = Bundle(url: resolved) else { return nil }
            let type = bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String
            // Finder uses its own package type. Only accept it at the system bundle.
            let isFinder = type == "FNDR" && resolved.path == finderPath && bundle.bundleIdentifier == "com.apple.finder"
            guard type == "APPL" || isFinder,
                  (bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool) != true,
                  let executable = bundle.executableURL,
                  FileManager.default.isExecutableFile(atPath: executable.path),
                  (try? executable.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else {
                return nil
            }
            // Keep the launch link but show the target's Finder name for aliases.
            return AppItem(url: url.standardizedFileURL, name: AppItem(url: resolved).name)
        }

        func scan(cancelled: () -> Bool) -> [AppItem] {
            let directories = roots.filter {
                guard let values = try? $0.resourceValues(forKeys: Self.metadata) else { return false }
                return values.isSymbolicLink == false && values.isDirectory == true
            }
            let allowed = (directories + [cryptex]).map { $0.resolvingSymlinksInPath().pathComponents }
            let system = [cryptex] + directories.filter { $0.path.hasPrefix("/System/") }
            let systemPaths = system.map { $0.resolvingSymlinksInPath().pathComponents }
            var apps: [String: AppItem] = [:]

            func visit(_ directory: URL, top: Bool) {
                guard !cancelled(),
                      let entries = try? FileManager.default.contentsOfDirectory(
                        at: directory, includingPropertiesForKeys: Array(Self.metadata)) else { return }
                for entry in entries {
                    if cancelled() { return }
                    guard let values = try? entry.resourceValues(forKeys: Self.metadata) else { continue }
                    let isApp = entry.pathExtension.lowercased() == "app"
                    if values.isSymbolicLink == true {
                        guard isApp else { continue }
                        let path = entry.resolvingSymlinksInPath().pathComponents
                        guard allowed.contains(where: { path.starts(with: $0) }),
                              values.isHidden != true || (top && systemPaths.contains { path.starts(with: $0) })
                        else { continue }
                    } else {
                        guard values.isHidden != true, values.isAliasFile != true,
                              values.isDirectory == true else { continue }
                        if !isApp {
                            if values.isPackage == false { visit(entry, top: false) }
                            continue
                        }
                    }
                    let location = entry.appLocation
                    guard apps[location] == nil, let app = Self.application(at: entry) else { continue }
                    apps[location] = app
                }
            }

            for root in directories { visit(root, top: true) }
            if !cancelled(), let finderApp = Self.application(at: finder) {
                apps[finder.appLocation] = finderApp
            }
            return apps.values.sorted(by: AppCatalog.ordered)
        }
    }

    static func ordered(_ a: AppItem, _ b: AppItem) -> Bool {
        let order = a.name.localizedStandardCompare(b.name)
        return order == .orderedSame ? a.id < b.id : order == .orderedAscending
    }

    private static let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private var current: BlockOperation?

    func load(_ discover: @escaping Discover, publish: @escaping ([AppItem], [String: String]) -> Void) {
        cancel()
        let job = BlockOperation()
        current = job
        job.addExecutionBlock { [weak self, weak job] in
            guard let job, !job.isCancelled else { return }
            let result = discover { job.isCancelled }
            var paths: [String: String] = [:]
            for app in result where !job.isCancelled { paths[app.id] = app.url.appLocation }
            let locations = paths
            DispatchQueue.main.async { [weak self] in
                guard let self, self.current === job, !job.isCancelled else { return }
                self.current = nil
                publish(result, locations)
            }
        }
        Self.workers.addOperation(job)
    }

    func cancel() {
        current?.cancel()
        current = nil
    }

    deinit { cancel() }
}
