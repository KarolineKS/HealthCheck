import AppKit
import Observation

enum Safety: Int, Comparable, Sendable {
    /// Regenerates by itself; deleting costs nothing but a slower first launch.
    case safe
    /// Can be recreated, but it takes effort (reinstall, re-download) — look first.
    case review
    /// May hold your own data.
    case caution

    static func < (a: Safety, b: Safety) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .safe: "Seguro"
        case .review: "Revisar"
        case .caution: "Cuidado"
        }
    }
}

struct CleanupItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let detail: String?
    let size: Int64
    let safety: Safety
    let lastUsed: Date?

    var id: String { url.path }
}

struct CleanupCategory: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    var items: [CleanupItem]

    var total: Int64 { items.reduce(0) { $0 + $1.size } }
}

struct TrashRecord: Codable, Identifiable, Hashable {
    let id: UUID
    let original: String
    let trashed: String
    let size: Int64
    let date: Date
    var restored: Bool

    var name: String { (original as NSString).lastPathComponent }
    var canRestore: Bool { !restored && FileManager.default.fileExists(atPath: trashed) }
}

struct CleanupReceipt {
    enum Action { case trash, delete, emptyTrash }

    struct Category: Identifiable {
        let id: String
        let title: String
        let count: Int
        let estimate: Int64
    }

    let action: Action
    let categories: [Category]
    let failedNames: [String]
    let diskBefore: DiskSnapshot
    let diskAfter: DiskSnapshot
    let date: Date

    var processedCount: Int { categories.reduce(0) { $0 + $1.count } }

    var diskChange: Int64? {
        guard diskBefore.total > 0, diskBefore.total == diskAfter.total,
              (0...diskBefore.total).contains(diskBefore.free),
              (0...diskAfter.total).contains(diskAfter.free) else { return nil }
        return diskAfter.free - diskBefore.free
    }

    static func summarize(_ categories: [CleanupCategory], succeeded: Set<String>) -> [Category] {
        categories.compactMap { category in
            let processed = category.items.filter { succeeded.contains($0.id) }
            guard !processed.isEmpty else { return nil }
            return Category(id: category.id, title: category.title, count: processed.count,
                            estimate: processed.reduce(0) { $0 + $1.size })
        }
    }
}

/// Finds space that can be won back and removes it in a reversible way:
/// by default everything goes to the Trash, and the history can put it back.
@Observable @MainActor
final class CleanupStore {
    private(set) var categories: [CleanupCategory] = []
    private(set) var isScanning = false
    private(set) var scanStatus = ""
    private(set) var lastScan: Date?
    private(set) var trashSize: Int64 = 0
    private(set) var history: [TrashRecord] = []
    private(set) var lastReceipt: CleanupReceipt?
    var selection = Set<String>()
    var message: String?
    var isWorking = false

    private var historyURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pulso", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("historico-limpeza.json")
    }

    init() {
        if let data = try? Data(contentsOf: historyURL),
           let records = try? JSONDecoder().decode([TrashRecord].self, from: data) {
            history = records
        }
    }

    var selectedItems: [CleanupItem] {
        categories.flatMap(\.items).filter { selection.contains($0.id) }
    }

    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var totalFound: Int64 { categories.reduce(0) { $0 + $1.total } }

    func selectAllSafe() {
        for item in categories.flatMap(\.items) where item.safety == .safe {
            selection.insert(item.id)
        }
    }

    // MARK: Scanning

    func scan() async {
        guard !isScanning, !isWorking else { return }
        isScanning = true
        selection.removeAll()
        defer {
            isScanning = false
            scanStatus = ""
            lastScan = Date()
        }

        let steps: [(String, @Sendable () -> CleanupCategory)] = [
            ("Caches de apps", { Scanner.appCaches() }),
            ("Logs", { Scanner.logs() }),
            ("Ferramentas de desenvolvimento", { Scanner.developerCaches() }),
            ("Downloads antigos", { Scanner.oldDownloads() }),
            ("Projetos esquecidos e arquivos grandes", { Scanner.deepScan() }),
        ]
        var found: [CleanupCategory] = []
        var seen = Set<String>()
        for (label, step) in steps {
            scanStatus = "Analisando \(label.lowercased())…"
            var category = await Task.detached(priority: .userInitiated) { step() }.value
            // A big file in Downloads shows up once, in the first category that finds it.
            category.items.removeAll { seen.contains($0.id) }
            seen.formUnion(category.items.map(\.id))
            if !category.items.isEmpty {
                found.append(category)
                categories = found
            }
        }
        categories = found
        trashSize = await Task.detached { Scanner.size(of: Scanner.trashURL) }.value
    }

    func refreshTrashSize() async {
        trashSize = await Task.detached { Scanner.size(of: Scanner.trashURL) }.value
    }

    // MARK: Removing

    /// Reversible: items go to the Trash and into the history, from where they can be restored.
    func moveSelectedToTrash() async {
        let items = selectedItems
        guard !items.isEmpty, !isWorking, !isScanning else { return }
        isWorking = true
        defer { isWorking = false }
        let before = DiskReader.read()
        var succeeded = Set<String>()
        var failures: [String] = []
        for item in items {
            var resulting: NSURL?
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &resulting)
                succeeded.insert(item.id)
                if let path = resulting?.path {
                    history.insert(TrashRecord(id: UUID(), original: item.url.path, trashed: path, size: item.size,
                                               date: Date(), restored: false), at: 0)
                }
            } catch {
                failures.append(item.name)
            }
        }
        finish(action: .trash, succeeded: succeeded, failures: failures, before: before)
    }

    /// Only offered after an explicit confirmation.
    func deleteSelectedPermanently() async {
        let items = selectedItems
        guard !items.isEmpty, !isWorking, !isScanning else { return }
        isWorking = true
        defer { isWorking = false }
        let before = DiskReader.read()
        let urls = items.map(\.url)
        let failed = await Task.detached { () -> Set<String> in
            Set(urls.compactMap { url in
                do { try FileManager.default.removeItem(at: url); return nil } catch { return url.path }
            })
        }.value
        finish(action: .delete, succeeded: Set(items.map(\.id)).subtracting(failed),
               failures: items.filter { failed.contains($0.id) }.map(\.name), before: before)
    }

    func restore(_ record: TrashRecord) {
        guard let index = history.firstIndex(of: record) else { return }
        let destination = URL(fileURLWithPath: record.original)
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: URL(fileURLWithPath: record.trashed), to: destination)
            history[index].restored = true
            saveHistory()
            message = "\(record.name) voltou para \(Fmt.shortPath(destination.deletingLastPathComponent().path))."
        } catch {
            message = "Não deu para restaurar \(record.name): \(error.localizedDescription)"
        }
    }

    /// Empties the Trash through Finder, exactly as the Finder menu does.
    func emptyTrash() async {
        guard !isWorking, !isScanning else { return }
        isWorking = true
        defer { isWorking = false }
        let before = DiskReader.read()
        guard let finder = NSAppleScript(source: "tell application \"Finder\" to empty trash") else {
            message = "Não foi possível preparar o comando do Finder."
            return
        }
        var error: NSDictionary?
        finder.executeAndReturnError(&error)
        if let error {
            lastReceipt = nil
            message = "O Finder não confirmou o esvaziamento: \(error[NSAppleScript.errorMessage] as? String ?? "permissão negada")."
        } else {
            message = nil
            lastReceipt = CleanupReceipt(action: .emptyTrash, categories: [], failedNames: [],
                                         diskBefore: before, diskAfter: DiskReader.read(), date: Date())
        }
        await refreshTrashSize()
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
    }

    private func finish(action: CleanupReceipt.Action, succeeded: Set<String>, failures: [String], before: DiskSnapshot) {
        lastReceipt = CleanupReceipt(action: action, categories: CleanupReceipt.summarize(categories, succeeded: succeeded),
                                     failedNames: failures, diskBefore: before, diskAfter: DiskReader.read(), date: Date())
        for index in categories.indices {
            categories[index].items.removeAll { succeeded.contains($0.id) }
        }
        categories.removeAll { $0.items.isEmpty }
        selection.subtract(succeeded)
        saveHistory()
        message = nil
        Task { await refreshTrashSize() }
    }

    private func saveHistory() {
        if history.count > 500 { history = Array(history.prefix(500)) }
        if let data = try? JSONEncoder().encode(history) { try? data.write(to: historyURL) }
    }
}

// MARK: - Scanner

enum Scanner {
    static let home = URL(fileURLWithPath: NSHomeDirectory())
    static let trashURL = home.appendingPathComponent(".Trash")
    static let minimumSize: Int64 = 1_000_000

    static func size(of url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
        if values.isDirectory != true {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                                              errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        return total
    }

    private static func children(of url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [])) ?? []
    }

    private static func lastModified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private static func appName(forBundleID id: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func appCaches() -> CleanupCategory {
        let folder = home.appendingPathComponent("Library/Caches")
        let items = children(of: folder).compactMap { url -> CleanupItem? in
            let size = size(of: url)
            guard size >= minimumSize else { return nil }
            let name = url.lastPathComponent
            return CleanupItem(url: url, name: appName(forBundleID: name) ?? name,
                               detail: appName(forBundleID: name) != nil ? name : nil,
                               size: size, safety: .safe, lastUsed: lastModified(url))
        }
        return CleanupCategory(id: "caches", title: "Caches de apps",
                               subtitle: "Arquivos temporários que cada app recria sozinho quando precisa.",
                               symbol: "square.stack.3d.up", items: items.sorted { $0.size > $1.size })
    }

    static func logs() -> CleanupCategory {
        let folder = home.appendingPathComponent("Library/Logs")
        let items = children(of: folder).compactMap { url -> CleanupItem? in
            let size = size(of: url)
            guard size >= minimumSize else { return nil }
            return CleanupItem(url: url, name: url.lastPathComponent, detail: nil, size: size, safety: .safe,
                               lastUsed: lastModified(url))
        }
        return CleanupCategory(id: "logs", title: "Logs", subtitle: "Registros antigos de apps e relatórios de travamento.",
                               symbol: "doc.text.magnifyingglass", items: items.sorted { $0.size > $1.size })
    }

    static func developerCaches() -> CleanupCategory {
        let candidates: [(String, String, String, Safety)] = [
            ("Library/Developer/Xcode/DerivedData", "Xcode · DerivedData", "Builds intermediários. O Xcode recompila.", .safe),
            ("Library/Developer/Xcode/iOS DeviceSupport", "Xcode · Suporte a iPhones", "Símbolos de iOS antigos; baixam de novo ao conectar.", .safe),
            ("Library/Developer/CoreSimulator/Caches", "Simuladores · cache", "Cache dos simuladores.", .safe),
            ("Library/Developer/Xcode/Archives", "Xcode · Archives", "Builds publicados. Úteis para ler relatórios de crash.", .review),
            (".npm/_cacache", "npm · cache", "Pacotes baixados. O npm baixa de novo.", .safe),
            ("Library/pnpm/store", "pnpm · store", "Pacotes compartilhados entre projetos.", .safe),
            (".bun/install/cache", "Bun · cache", "Pacotes baixados.", .safe),
            (".yarn/berry/cache", "Yarn · cache", "Pacotes baixados.", .safe),
            (".gradle/caches", "Gradle · cache", "Dependências Android/Java.", .safe),
            (".m2/repository", "Maven · repositório", "Dependências Java; baixam de novo.", .review),
            (".cargo/registry/cache", "Cargo · cache", "Crates do Rust baixados.", .safe),
            (".composer/cache", "Composer · cache", "Pacotes PHP baixados.", .safe),
            (".cache/pip", "pip · cache", "Pacotes Python baixados.", .safe),
            (".cache/uv", "uv · cache", "Pacotes Python baixados.", .safe),
            (".cache/huggingface", "Hugging Face · modelos", "Modelos de IA baixados — podem ser grandes para baixar de novo.", .review),
            ("go/pkg/mod", "Go · módulos", "Dependências Go.", .review),
            (".expo", "Expo · cache", "Cache do Expo.", .safe),
            (".android/cache", "Android · cache", "Cache das ferramentas Android.", .safe),
        ]
        let items = candidates.compactMap { relative, name, detail, safety -> CleanupItem? in
            let url = home.appendingPathComponent(relative)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let size = size(of: url)
            guard size >= minimumSize else { return nil }
            return CleanupItem(url: url, name: name, detail: detail, size: size, safety: safety, lastUsed: lastModified(url))
        }
        return CleanupCategory(id: "dev", title: "Ferramentas de desenvolvimento",
                               subtitle: "Caches de Xcode, npm, pnpm, Gradle, pip e afins. Baixam ou recompilam de novo quando preciso.",
                               symbol: "hammer", items: items.sorted { $0.size > $1.size })
    }

    static func oldDownloads(olderThan days: Int = 60) -> CleanupCategory {
        let folder = home.appendingPathComponent("Downloads")
        let limit = Date().addingTimeInterval(-Double(days) * 86_400)
        let keys: Set<URLResourceKey> = [.contentAccessDateKey, .contentModificationDateKey, .addedToDirectoryDateKey]
        let items = children(of: folder).compactMap { url -> CleanupItem? in
            guard !url.lastPathComponent.hasPrefix(".") else { return nil }
            let values = try? url.resourceValues(forKeys: keys)
            let used = [values?.contentAccessDate, values?.contentModificationDate, values?.addedToDirectoryDate]
                .compactMap { $0 }.max()
            guard let used, used < limit else { return nil }
            let size = size(of: url)
            guard size >= minimumSize else { return nil }
            return CleanupItem(url: url, name: url.lastPathComponent, detail: nil, size: size, safety: .review, lastUsed: used)
        }
        return CleanupCategory(id: "downloads", title: "Downloads antigos",
                               subtitle: "Arquivos em Downloads que você não abre há mais de \(days) dias.",
                               symbol: "arrow.down.circle", items: items.sorted { $0.size > $1.size })
    }

    /// One walk through the home folder finding both forgotten dependency folders and very large files.
    static func deepScan(staleAfter days: Int = 30, largeFile: Int64 = 1_000_000_000) -> CleanupCategory {
        let skip: Set<String> = ["Library", ".Trash", ".git", "Applications", ".docker", ".orbstack", "Pictures", "Music"]
        let dependencyFolders: [String: String] = [
            "node_modules": "npm install",
            ".venv": "recriar o ambiente Python",
            "venv": "recriar o ambiente Python",
            "Pods": "pod install",
        ]
        let limit = Date().addingTimeInterval(-Double(days) * 86_400)
        let keys: [URLResourceKey] = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isPackageKey]
        guard let enumerator = FileManager.default.enumerator(at: home, includingPropertiesForKeys: keys, options: [],
                                                              errorHandler: { _, _ in true }) else {
            return CleanupCategory(id: "deep", title: "", subtitle: "", symbol: "", items: [])
        }
        var items: [CleanupItem] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                if enumerator.level > 8 || skip.contains(name) || values?.isPackage == true {
                    enumerator.skipDescendants()
                    continue
                }
                if let reinstall = dependencyFolders[name] ?? (name == "vendor" && hasSibling(url, "composer.json") ? "composer install" : nil)
                    ?? (name == "target" && hasSibling(url, "Cargo.toml") ? "cargo build" : nil) {
                    enumerator.skipDescendants()
                    let project = url.deletingLastPathComponent()
                    let touched = projectLastTouched(project)
                    if let touched, touched > limit { continue }
                    let size = size(of: url)
                    guard size >= 20_000_000 else { continue }
                    items.append(CleanupItem(url: url, name: "\(project.lastPathComponent)/\(name)",
                                             detail: "\(Fmt.shortPath(project.path)) · volta com `\(reinstall)`",
                                             size: size, safety: .review, lastUsed: touched))
                    continue
                }
                if name.hasPrefix(".") && name != ".venv" { enumerator.skipDescendants() }
            } else {
                let size = Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
                if size >= largeFile {
                    items.append(CleanupItem(url: url, name: name, detail: Fmt.shortPath(url.deletingLastPathComponent().path),
                                             size: size, safety: .caution, lastUsed: lastModified(url)))
                }
            }
        }
        return CleanupCategory(id: "deep", title: "Projetos parados e arquivos grandes",
                               subtitle: "node_modules, .venv, vendor e Pods de projetos sem mexer há \(days)+ dias, e arquivos acima de 1 GB. Confira antes: arquivos grandes podem ser seus.",
                               symbol: "shippingbox.and.arrow.backward", items: items.sorted { $0.size > $1.size })
    }

    private static func hasSibling(_ url: URL, _ name: String) -> Bool {
        FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appendingPathComponent(name).path)
    }

    /// When the project itself (not its dependencies) last changed.
    private static func projectLastTouched(_ project: URL) -> Date? {
        let ignore: Set<String> = ["node_modules", ".venv", "venv", "vendor", "target", "Pods", ".git"]
        return children(of: project)
            .filter { !ignore.contains($0.lastPathComponent) }
            .compactMap(lastModified)
            .max()
    }
}
