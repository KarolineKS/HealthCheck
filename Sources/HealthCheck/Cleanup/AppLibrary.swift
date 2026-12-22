import AppKit

/// An app the person installed, with what it occupies on disk.
struct InstalledApp: Identifiable, Sendable, Hashable {
    let url: URL
    let name: String
    let bundleID: String?
    let version: String?
    let fromAppStore: Bool
    let lastUsed: Date?
    var appBytes: Int64?
    var dataBytes: Int64?
    var cacheBytes: Int64?
    var id: String { url.path }

    var totalBytes: Int64 { (appBytes ?? 0) + (dataBytes ?? 0) + (cacheBytes ?? 0) }

    /// Unused for six months or more.
    func rarelyUsed(now: Date = Date()) -> Bool {
        guard let lastUsed else { return false }
        return now.timeIntervalSince(lastUsed) > 180 * 86_400
    }
}

enum AppLibrary {
    /// Apps in /Applications and ~/Applications, including one level of vendor folders ("Adobe Photoshop 2025/…").
    static func scan(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                     roots: [URL]? = nil) -> [InstalledApp] {
        let fm = FileManager.default
        let folders = roots ?? [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        var bundles: [URL] = []
        for folder in folders {
            for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                     options: [.skipsHiddenFiles])) ?? [] {
                if item.pathExtension == "app" {
                    bundles.append(item)
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    bundles += ((try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil,
                                                             options: [.skipsHiddenFiles])) ?? [])
                        .filter { $0.pathExtension == "app" }
                }
            }
        }
        var seen = Set<String>()
        return bundles.compactMap { url -> InstalledApp? in
            let resolved = url.resolvingSymlinksInPath()
            guard seen.insert(resolved.path).inserted else { return nil }
            let bundle = Bundle(url: resolved)
            let info = bundle?.infoDictionary ?? [:]
            let receipt = resolved.appendingPathComponent("Contents/_MASReceipt/receipt").path
            return InstalledApp(
                url: resolved,
                name: fm.displayName(atPath: resolved.path).replacingOccurrences(of: ".app", with: ""),
                bundleID: bundle?.bundleIdentifier,
                version: info["CFBundleShortVersionString"] as? String,
                fromAppStore: fm.fileExists(atPath: receipt),
                lastUsed: NSMetadataItem(url: resolved)?.value(forAttribute: "kMDItemLastUsedDate") as? Date)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Settings and data the app keeps in the user's Library, outside the sandbox containers (which macOS protects
    /// and Time Machine already covers). Only paths that exist are returned.
    static func dataLocations(for app: InstalledApp, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let library = home.appendingPathComponent("Library")
        var candidates: [URL] = []
        if let id = app.bundleID, AppCacheAudit.validBundleID(id) {
            candidates.append(library.appendingPathComponent("Application Support/\(id)"))
            candidates.append(library.appendingPathComponent("Preferences/\(id).plist"))
        }
        if safeFolderName(app.name) {
            candidates.append(library.appendingPathComponent("Application Support/\(app.name)"))
        }
        var seen = Set<String>()
        return candidates.filter { FileManager.default.fileExists(atPath: $0.path) && seen.insert($0.path).inserted }
    }

    static func cacheLocation(for app: InstalledApp) -> URL? {
        app.bundleID.flatMap { AppCacheAudit.cacheURL(root: AppCacheAudit.root, bundleID: $0) }
    }

    /// A plain name, not a path trick or a generic folder shared by many apps.
    static func safeFolderName(_ name: String) -> Bool {
        let generic: Set<String> = ["", ".", "..", "Apple", "Google", "Microsoft", "Adobe", "CrashReporter", "Caches"]
        return !generic.contains(name) && !name.contains("/") && !name.hasPrefix(".") && name.count <= 120
    }

    /// Allocated size of a file or folder, without following links. Nil when the size can't be read.
    static func size(of url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        if values.isDirectory != true { return Int64(values.totalFileAllocatedSize ?? 0) }
        guard let entries = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                                                           options: [], errorHandler: { _, _ in true }) else { return nil }
        var total: Int64 = 0
        for case let entry as URL in entries {
            if Task.isCancelled { return nil }
            total += Int64((try? entry.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    static func measure(_ app: InstalledApp) -> InstalledApp {
        var app = app
        app.appBytes = size(of: app.url)
        app.dataBytes = dataLocations(for: app).compactMap(size(of:)).reduce(0, +)
        app.cacheBytes = cacheLocation(for: app).flatMap(AppCacheAudit.measure)
        return app
    }
}

/// Copies an app and its settings into a dated folder somewhere the person chose. It only reads the originals.
enum AppBackup {
    enum Failure: LocalizedError {
        case insideSource, noSpace(needed: Int64, available: Int64), copy(String)

        var errorDescription: String? {
            switch self {
            case .insideSource: "Escolhe uma pasta fora do app e dos dados dele."
            case let .noSpace(needed, available):
                "Falta espaço no destino: precisa de \(Fmt.disk(needed)) e há \(Fmt.disk(available))."
            case let .copy(message): "Não deu para copiar: \(message)"
            }
        }
    }

    static func folderName(for app: InstalledApp, at date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "pt_BR")
        format.dateFormat = "yyyy-MM-dd HH'h'mm"
        let version = app.version.map { " \($0)" } ?? ""
        return "\(app.name)\(version) – \(format.string(from: date))".replacingOccurrences(of: "/", with: "-")
    }

    /// True when the destination sits on the same disk as the app: it guards against mistakes, not a broken disk.
    static func sameDisk(_ destination: URL, as app: InstalledApp) -> Bool {
        func volume(_ url: URL) -> String? {
            (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
        }
        guard let a = volume(destination), let b = volume(app.url) else { return false }
        return a == b
    }

    static func run(_ app: InstalledApp, to destination: URL,
                    home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date()) async throws -> URL {
        let sources = [app.url] + AppLibrary.dataLocations(for: app, home: home)
        let target = destination.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        for source in sources where target.hasPrefix(source.standardizedFileURL.resolvingSymlinksInPath().path + "/") {
            throw Failure.insideSource
        }
        let needed = sources.compactMap(AppLibrary.size(of:)).reduce(0, +)
        let available = (try? destination.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? .max
        guard available > needed + needed / 20 + 100_000_000 else { throw Failure.noSpace(needed: needed, available: available) }

        let folder = destination.appendingPathComponent("HealthCheck Backups", isDirectory: true)
            .appendingPathComponent(folderName(for: app, at: now), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = home.appendingPathComponent("Library").standardizedFileURL.path + "/"
        for source in sources {
            // The app keeps its own name; data keeps its path inside Library, so restoring is a drag back.
            let relative = source.standardizedFileURL.path.hasPrefix(library)
                ? "Dados/" + String(source.standardizedFileURL.path.dropFirst(library.count))
                : source.lastPathComponent
            let copy = folder.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            let result = await Shell.run("/usr/bin/ditto", [source.path, copy.path], timeout: 3600)
            guard result.ok else { throw Failure.copy(result.errorMessage) }
        }
        try readme(for: app, hasData: sources.count > 1).write(to: folder.appendingPathComponent("LEIA-ME.txt"),
                                                                atomically: true, encoding: .utf8)
        return folder
    }

    static func readme(for app: InstalledApp, hasData: Bool) -> String {
        var lines = [
            "Backup de \(app.name)\(app.version.map { " \($0)" } ?? "") feito pelo HealthCheck.",
            "",
            "Para restaurar:",
            "1. Feche o \(app.name).",
            "2. Arraste \(app.url.lastPathComponent) para a pasta Aplicativos.",
        ]
        if hasData {
            lines += [
                "3. No Finder, use Ir → Ir para a Pasta… e digite ~/Library.",
                "4. Copie o conteúdo da pasta Dados deste backup para lá, nas mesmas pastas (Application Support, Preferences).",
            ]
        }
        if app.fromAppStore {
            lines += ["", "Este app veio da App Store: também dá para reinstalar de graça pela loja."]
        }
        lines += ["", "Dados guardados dentro de containers protegidos pelo macOS não entram aqui. O Time Machine cobre esses."]
        return lines.joined(separator: "\n") + "\n"
    }
}
