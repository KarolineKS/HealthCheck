import SwiftUI

struct AppCacheView: View {
    var onMoved: () -> Void = {}
    @State private var rows: [AppCacheCandidate]?
    @State private var scanning = false
    @State private var moving = false
    @State private var query = ""
    @State private var pending: AppCacheCandidate?
    @State private var showConfirm = false
    @State private var receipt: Receipt?
    @State private var failure: String?
    @State private var limit = 10

    private struct Receipt {
        let name: String
        let bytes: Int64
    }

    var body: some View {
        Card(title: "Cache por app", symbol: "square.stack.3d.up", accent: .cleanup) {
            Text("Revise o que ocupa espaço na pasta de caches do teu usuário. Só aparecem pastas que correspondem a um app instalado.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button {
                    Task { await scan() }
                } label: {
                    Label(rows == nil ? "Medir caches" : "Atualizar leitura", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(scanning || moving)
                if scanning { ProgressView().controlSize(.small).accessibilityLabel("Medindo caches") }
                if let rows {
                    Spacer(minLength: 8)
                    Text("\(rows.count) apps identificados").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let receipt {
                Label("\(receipt.name): \(Fmt.disk(receipt.bytes)) movidos para a Lixeira.", systemImage: "checkmark.circle")
                    .font(.callout.weight(.medium))
                Text("É o tamanho medido antes de mover, não espaço já liberado. Dá pra restaurar no Finder pela Lixeira antes de esvaziá-la.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let rows, !rows.isEmpty {
                TextField("Buscar por app ou identificador", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Buscar cache por app")
                let matches = rows.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
                    || $0.bundleID.localizedCaseInsensitiveContains(query) }
                if matches.isEmpty {
                    Text("Nenhum app corresponde à busca.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(matches.prefix(limit)) { item in
                    Divider().opacity(0.5)
                    row(item)
                }
                if matches.count > limit {
                    Button("Mostrar mais apps") { limit += 10 }.buttonStyle(.link)
                }
            } else if rows != nil {
                Text("Não foi encontrada nenhuma pasta de cache identificada nesta leitura.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("Documentos, senhas, preferências e pastas de dados dos apps ficam fora da ação. Ao reabrir o app, alguns arquivos temporários podem ser recriados ou baixados de novo.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .confirmationDialog("Mover o cache para a Lixeira?", isPresented: $showConfirm, titleVisibility: .visible,
                            presenting: pending) { item in
            Button("Mover para a Lixeira", role: .destructive) { Task { await move(item) } }
            Button("Cancelar", role: .cancel) {}
        } message: { item in
            Text("Só a pasta de cache identificada de \(item.name) (\(item.bytes.map(Fmt.disk) ?? "tamanho desconhecido")). Salve teu trabalho e deixe o app fechado até terminar. Alguns dados temporários podem precisar ser baixados de novo.")
        }
    }

    private func row(_ item: AppCacheCandidate) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.callout.weight(.semibold)).lineLimit(1)
                Text(item.bundleID).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(item.bytes.map(Fmt.disk) ?? "Não verificado")
                .font(.caption.weight(.semibold)).monospacedDigit()
            if item.isInUse == true {
                Label("Feche o app primeiro", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
            } else if item.isInUse == nil || item.bytes == nil {
                Label("Revisão bloqueada", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
                    .help("Não deu para confirmar o estado do app ou verificar toda a pasta.")
            } else if let bytes = item.bytes, bytes > 0 {
                Button("Revisar…") {
                    pending = item
                    showConfirm = true
                }
                .buttonStyle(.bordered)
                .disabled(moving || scanning)
            }
        }
    }

    @MainActor private func scan() async {
        guard !scanning else { return }
        scanning = true
        defer { scanning = false }
        let apps = AppCacheAudit.installedCacheApps()
        let running = AppCacheAudit.running()
        guard let apps else { failure = "Não foi possível ler a pasta de caches do usuário."; rows = nil; return }
        failure = nil
        rows = await Task.detached(priority: .utility) {
            apps.map { app in
                let dir = AppCacheAudit.cacheURL(root: AppCacheAudit.root, bundleID: app.id)
                let stamp = dir.flatMap(AppCacheAudit.directoryStamp)
                let size = dir.flatMap(AppCacheAudit.measure)
                let bytes = dir.flatMap(AppCacheAudit.directoryStamp) == stamp ? size : nil
                return AppCacheCandidate(bundleID: app.id, name: app.name, app: app.url, bytes: bytes, stamp: stamp,
                                         isInUse: running.isInUse(bundleID: app.id, app: app.url))
            }.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
        }.value
    }

    @MainActor private func move(_ candidate: AppCacheCandidate) async {
        guard !moving, !scanning else { return }
        moving = true
        defer { moving = false }
        failure = nil
        receipt = nil
        do {
            let bytes = try await AppCacheAudit.moveToTrash(candidate)
            receipt = Receipt(name: candidate.name, bytes: bytes)
            onMoved()
            await scan()
        } catch AppCacheAudit.Failure.inUse {
            failure = "O app ou um processo dele ainda está aberto. Feche pelo próprio app e atualize a leitura."
        } catch AppCacheAudit.Failure.unverified {
            failure = "Não foi possível confirmar se o app está fechado. Nada foi movido."
        } catch AppCacheAudit.Failure.changed {
            failure = "A leitura mudou ou a pasta não passou na verificação. Atualize a lista e revise de novo."
        } catch {
            failure = "O macOS não confirmou a transferência para a Lixeira. Confira a pasta e tente uma nova leitura."
        }
    }
}
