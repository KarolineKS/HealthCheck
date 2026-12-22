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
    /// Which file was measured, so a different one that takes its place later is never deleted for it.
    var identity: ItemIdentity? = nil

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
    /// nil when macOS doesn't let the app look inside the Trash (no Full Disk Access). Never confuse it with "empty".
    private(set) var trashSize: Int64?
    /// Set when Finder automation was refused, so the screen can offer the right settings page.
    private(set) var needsFinderPermission = false
    private(set) var history: [TrashRecord] = []
    private(set) var lastReceipt: CleanupReceipt?
    var selection = Set<String>()
    var message: String?
    var isWorking = false

    private var historyURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HealthCheck", isDirectory: true)
        if !AppMode.isReadOnly { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        return folder.appendingPathComponent("historico-limpeza.json")
    }

    init() {
        guard !AppMode.isReadOnly else {
            history = (try? JSONDecoder().decode([TrashRecord].self, from: Data(contentsOf: historyURL))) ?? []
            return
        }
        let loaded = TrashHistoryFile.load(historyURL)
        history = loaded.records
        if loaded.damaged { message = "Parte do histórico de limpeza não pôde ser lida e foi guardada à parte." }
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
            for index in category.items.indices {
                category.items[index].identity = ItemIdentity(path: category.items[index].url.path)
            }
            seen.formUnion(category.items.map(\.id))
            if !category.items.isEmpty {
                found.append(category)
                categories = found
            }
        }
        categories = found
        trashSize = await Task.detached { TrashEmptier.size() }.value
    }

    func refreshTrashSize() async {
        trashSize = await Task.detached { TrashEmptier.size() }.value
    }

    // MARK: Removing

    /// Reversible: items go to the Trash and into the history, from where they can be restored.
    func moveSelectedToTrash() async {
        let items = selectedItems
        guard !items.isEmpty, !isWorking, !isScanning else { return }
        isWorking = true
        message = nil
        defer { isWorking = false }
        let before = await DiskReader.readInBackground()
        var succeeded = Set<String>()
        var failures: [String] = []
        for item in items {
            var resulting: NSURL?
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &resulting)
                succeeded.insert(item.id)
                if let path = resulting?.path {
                    let identity = ItemIdentity(path: path)
                    history.insert(TrashRecord(id: UUID(), original: item.url.path, trashed: path, size: item.size,
                                               date: Date(), restored: false,
                                               volume: identity?.volume, inode: identity?.inode), at: 0)
                }
            } catch {
                failures.append(item.name)
            }
        }
        saveHistory() // before anything slow: the undo must survive a quit right after the cleanup
        await finish(action: .trash, succeeded: succeeded, failures: failures, before: before)
    }

    /// Only offered after an explicit confirmation.
    func deleteSelectedPermanently() async {
        let items = selectedItems
        guard !items.isEmpty, !isWorking, !isScanning else { return }
        isWorking = true
        message = nil
        defer { isWorking = false }
        let before = await DiskReader.readInBackground()
        let (failed, changed) = await Task.detached { Self.deletePermanently(items) }.value
        await finish(action: .delete, succeeded: Set(items.map(\.id)).subtracting(failed).subtracting(changed),
                     failures: items.filter { failed.contains($0.id) }.map(\.name)
                        + items.filter { changed.contains($0.id) }.map { "\($0.name) (mudou desde a análise, não apagado)" },
                     before: before)
    }

    /// Deletes only what is still the same file that was analysed.
    nonisolated static func deletePermanently(_ items: [CleanupItem]) -> (failed: Set<String>, changed: Set<String>) {
        var failed = Set<String>(), changed = Set<String>()
        for item in items {
            guard let identity = item.identity, ItemIdentity(path: item.url.path) == identity else {
                changed.insert(item.id)
                continue
            }
            do { try FileManager.default.removeItem(at: item.url) } catch { failed.insert(item.id) }
        }
        return (failed, changed)
    }

    /// `trustingPath`: the person accepted restoring a record from an old version, which can't be verified.
    func restore(_ record: TrashRecord, trustingPath: Bool = false) {
        guard let index = history.firstIndex(of: record) else { return }
        switch record.restoreCheck {
        case .ready: break
        case .unverified where trustingPath: break
        case .unverified: return
        case .otherItem:
            message = "Na Lixeira, nesse lugar, está outro item com o mesmo nome. O item limpo não está mais lá."
            return
        case .gone:
            message = "\(record.name) não está mais na Lixeira."
            return
        }
        let destination = URL(fileURLWithPath: record.original)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            message = "Já existe outro \(record.name) no lugar de origem (o app pode ter criado de novo). Não troquei nada; o antigo continua na Lixeira."
            return
        }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: URL(fileURLWithPath: record.trashed), to: destination)
            history[index].restored = true
            message = "\(record.name) voltou para \(Fmt.shortPath(destination.deletingLastPathComponent().path))."
            saveHistory()
        } catch {
            message = "Não deu para restaurar \(record.name): \(error.localizedDescription)"
        }
    }

    /// Empties the Trash through Finder, exactly as the Finder menu does. Returns what really happened.
    @discardableResult
    func emptyTrash() async -> TrashEmptier.Outcome {
        guard !isWorking, !isScanning else { return .failed("outra limpeza está em andamento. Espere ela terminar.") }
        isWorking = true
        defer { isWorking = false }
        needsFinderPermission = false
        lastReceipt = nil
        let before = await DiskReader.readInBackground()
        let outcome = await TrashEmptier.empty()
        if outcome.isEmpty {
            message = outcome == .alreadyEmpty ? outcome.message + "." : nil
            if outcome != .alreadyEmpty {
                lastReceipt = CleanupReceipt(action: .emptyTrash, categories: [], failedNames: [], diskBefore: before,
                                             diskAfter: await DiskReader.readInBackground(), date: Date())
            }
        } else {
            needsFinderPermission = outcome == .denied
            message = outcome.message
        }
        await refreshTrashSize()
        return outcome
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
    }

    private func finish(action: CleanupReceipt.Action, succeeded: Set<String>, failures: [String], before: DiskSnapshot) async {
        let after = await DiskReader.readInBackground()
        lastReceipt = CleanupReceipt(action: action, categories: CleanupReceipt.summarize(categories, succeeded: succeeded),
                                     failedNames: failures, diskBefore: before, diskAfter: after, date: Date())
        for index in categories.indices {
            categories[index].items.removeAll { succeeded.contains($0.id) }
        }
        categories.removeAll { $0.items.isEmpty }
        selection.subtract(succeeded)
        Task { await refreshTrashSize() }
    }

    private func saveHistory() {
        if history.count > 500 { history = Array(history.prefix(500)) }
        guard !AppMode.isReadOnly else { return }
        do {
            try TrashHistoryFile.save(history, to: historyURL)
        } catch {
            message = "Não consegui salvar o histórico de limpeza: \(error.localizedDescription) O desfazer desta limpeza pode não ficar disponível depois de fechar o app."
        }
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
    /// Looks inside its folders too: editing `src/app/page.tsx` doesn't change the date of `src`.
    static func projectLastTouched(_ project: URL) -> Date? {
        let ignore: Set<String> = ["node_modules", ".venv", "venv", "vendor", "target", "Pods", ".git", ".next", "dist", "build"]
        // Every commit, checkout or `git add` rewrites the index.
        var newest = lastModified(project.appendingPathComponent(".git/index"))
        guard let walker = FileManager.default.enumerator(at: project, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                                                          options: [.skipsPackageDescendants]) else { return newest }
        var seen = 0
        for case let url as URL in walker {
            if ignore.contains(url.lastPathComponent) { walker.skipDescendants(); continue }
            if walker.level >= 6 { walker.skipDescendants() }
            seen += 1
            if seen > 5_000 { return Date() } // too big to be sure: better to treat it as in use
            if let date = lastModified(url), date > newest ?? .distantPast { newest = date }
        }
        return newest
    }
}
