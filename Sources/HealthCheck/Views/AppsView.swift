import AppKit
import SwiftUI

struct AppsView: View {
    enum Order: String, CaseIterable { case size = "Maior", unused = "Menos usado", name = "Nome" }

    @AppStorage("appBackupFolder") private var backupFolder = ""
    @State private var apps: [InstalledApp] = []
    @State private var loading = true
    @State private var running: Set<String> = []
    @State private var query = ""
    @State private var order: Order = .size
    @State private var busy: String?
    @State private var confirmCache: InstalledApp?
    @State private var messages: [String: (text: String, folder: URL?, failed: Bool)] = [:]

    var body: some View {
        Page("Meus apps", subtitle: "Quanto cada app ocupa, quando foi usado, limpeza de cache segura e backup num lugar seguro.",
             symbol: "square.grid.2x2", accent: .cleanup) {
            TextField("Buscar app", text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
        } content: {
            backupCard
            HStack {
                Picker("Ordenar", selection: $order) {
                    ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 300)
                Spacer()
                if loading { ProgressView().controlSize(.small); Text("Medindo os apps…").foregroundStyle(.secondary) }
                else { Text("\(apps.count) apps · \(Fmt.disk(apps.map(\.totalBytes).reduce(0, +)))").foregroundStyle(.secondary) }
            }
            Card {
                let list = visible
                if list.isEmpty && !loading {
                    Text("Nenhum app com “\(query)”.").foregroundStyle(.secondary)
                }
                ForEach(Array(list.enumerated()), id: \.element.id) { index, app in
                    if index > 0 { Divider().opacity(0.5) }
                    row(app)
                }
            }
        }
        .task { await load() }
        .confirmationDialog(confirmCache.map { "Limpar o cache do \($0.name)?" } ?? "",
                            isPresented: Binding(get: { confirmCache != nil }, set: { if !$0 { confirmCache = nil } }),
                            presenting: confirmCache) { app in
            Button("Mover \(Fmt.disk(app.cacheBytes ?? 0)) para a Lixeira") { Task { await clearCache(app) } }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in
            Text("Cache são cópias temporárias: o app recria o que precisar. Teus arquivos e configurações não são tocados, e dá para recuperar pela Lixeira.")
        }
    }

    // MARK: Backup destination

    private var destination: URL? { backupFolder.isEmpty ? nil : URL(fileURLWithPath: backupFolder) }

    private var backupCard: some View {
        Card(title: "Onde guardar os backups", symbol: "externaldrive.badge.checkmark", accent: .cleanup) {
            Text("O backup copia o app e as configurações dele para uma pasta. Nada é apagado do Mac.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let destination {
                    Label(destination.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"), systemImage: "folder")
                        .lineLimit(1).truncationMode(.middle)
                } else {
                    Text("Nenhuma pasta escolhida ainda.").foregroundStyle(.secondary)
                }
                Spacer()
                Button(destination == nil ? "Escolher pasta…" : "Trocar…", action: chooseFolder)
            }
            if let destination, let sample = apps.first, AppBackup.sameDisk(destination, as: sample) {
                Label("Essa pasta está no mesmo disco do Mac. Protege contra apagar sem querer, mas não se o disco falhar. Um HD externo ou o iCloud Drive é mais seguro.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Dica: um HD externo ou o iCloud Drive guardam a cópia longe do disco do Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Guardar aqui"
        panel.message = "Escolhe onde guardar os backups dos apps (de preferência um HD externo ou o iCloud Drive)."
        if panel.runModal() == .OK, let url = panel.url { backupFolder = url.path }
    }

    // MARK: List

    private var visible: [InstalledApp] {
        let q = Glossary.fold(query.trimmingCharacters(in: .whitespaces))
        let filtered = q.isEmpty ? apps : apps.filter { Glossary.fold($0.name).contains(q) }
        switch order {
        case .size: return filtered.sorted { $0.totalBytes > $1.totalBytes }
        case .name: return filtered
        case .unused: return filtered.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        }
    }

    private func row(_ app: InstalledApp) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(app.name).font(.headline)
                    if let version = app.version { Text(version).font(.caption).foregroundStyle(.secondary) }
                    if app.fromAppStore { tag("App Store") }
                    if app.rarelyUsed() { tag("Pouco usado") }
                }
                Text(sizes(app)).font(.callout).foregroundStyle(.secondary)
                Text(lastUsed(app)).font(.caption).foregroundStyle(.secondary)
                if let message = messages[app.id] {
                    HStack(spacing: 8) {
                        Label(message.text, systemImage: message.failed ? "xmark.octagon" : "checkmark.circle")
                            .foregroundStyle(message.failed ? .red : .green)
                        if let folder = message.folder {
                            Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                                .buttonStyle(.link)
                        }
                    }
                    .font(.callout)
                }
            }
            Spacer()
            if busy == app.id {
                ProgressView().controlSize(.small)
            } else {
                HStack {
                    if let cache = app.cacheBytes, cache > 1_000_000 {
                        Button("Limpar cache") { confirmCache = app }
                            .help("Move \(Fmt.disk(cache)) de cache para a Lixeira. O app precisa estar fechado.")
                    }
                    Button("Fazer backup") { Task { await backup(app) } }
                        .disabled(destination == nil)
                        .help(destination == nil ? "Escolhe antes onde guardar os backups." : "Copia o app e as configurações para a pasta de backups.")
                }
                .disabled(busy != nil)
            }
        }
        .padding(.vertical, 4)
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
    }

    private func sizes(_ app: InstalledApp) -> String {
        guard let bytes = app.appBytes else { return "Medindo…" }
        var parts = ["App \(Fmt.disk(bytes))"]
        if let data = app.dataBytes, data > 0 { parts.append("dados \(Fmt.disk(data))") }
        if let cache = app.cacheBytes, cache > 0 { parts.append("cache \(Fmt.disk(cache))") }
        return parts.joined(separator: " · ")
    }

    private func lastUsed(_ app: InstalledApp) -> String {
        if let id = app.bundleID, running.contains(id) { return "Aberto agora" }
        guard let date = app.lastUsed else { return "Sem registro de uso" }
        let days = Int(Date().timeIntervalSince(date) / 86_400)
        switch days {
        case ..<1: return "Usado hoje"
        case 1: return "Usado ontem"
        case 2..<60: return "Usado há \(days) dias"
        case 60..<730: return "Usado há \(days / 30) meses"
        default: return "Usado há \(days / 365) anos"
        }
    }

    // MARK: Actions

    private func load() async {
        loading = true
        running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        apps = await Task.detached(priority: .utility) { AppLibrary.scan() }.value
        // Measure the largest folders in the background, a few at a time, updating as each finishes.
        await withTaskGroup(of: InstalledApp.self) { group in
            var pending = apps[...]
            for _ in 0..<4 { if let next = pending.popFirst() { group.addTask { AppLibrary.measure(next) } } }
            for await measured in group {
                if let index = apps.firstIndex(where: { $0.id == measured.id }) { apps[index] = measured }
                if let next = pending.popFirst() { group.addTask { AppLibrary.measure(next) } }
            }
        }
        loading = false
    }

    private func backup(_ app: InstalledApp) async {
        guard let destination else { return }
        busy = app.id
        defer { busy = nil }
        do {
            let folder = try await AppBackup.run(app, to: destination)
            messages[app.id] = ("Backup salvo", folder, false)
        } catch {
            messages[app.id] = (error.localizedDescription, nil, true)
        }
    }

    private func clearCache(_ app: InstalledApp) async {
        guard let id = app.bundleID, let dir = AppLibrary.cacheLocation(for: app) else { return }
        busy = app.id
        defer { busy = nil }
        let stamp = AppCacheAudit.directoryStamp(dir)
        let bytes = await Task.detached(priority: .utility) { AppCacheAudit.measure(dir) }.value
        let candidate = AppCacheCandidate(bundleID: id, name: app.name, app: app.url, bytes: bytes, stamp: stamp,
                                          isInUse: AppCacheAudit.running().isInUse(bundleID: id, app: app.url))
        do {
            let freed = try await AppCacheAudit.moveToTrash(candidate)
            messages[app.id] = ("\(Fmt.disk(freed)) de cache foram para a Lixeira", nil, false)
            if let index = apps.firstIndex(where: { $0.id == app.id }) { apps[index].cacheBytes = 0 }
        } catch AppCacheAudit.Failure.inUse {
            messages[app.id] = ("Feche o \(app.name) e tenta de novo: o cache não é limpo com o app aberto.", nil, true)
        } catch {
            messages[app.id] = ("O cache mudou ou não deu para conferir. Nada foi apagado.", nil, true)
        }
    }
}
