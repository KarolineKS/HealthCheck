import SwiftUI

struct CleanupView: View {
    @Environment(CleanupStore.self) private var store
    @Environment(SystemMonitor.self) private var system
    @State private var confirmDelete = false
    @State private var confirmEmptyTrash = false
    @State private var showHistory = false
    @State private var historyLimit = 30
    @State private var unverified: TrashRecord?

    /// A disk that is almost full must not look green.
    private var diskAlert: Color? {
        switch AttentionRules.diskLevel(capacity: system.disk.total, free: system.disk.free) {
        case .critical: Color(hex: 0xE5534B)
        case .low: Color(hex: 0xE8A33D)
        case .normal: nil
        }
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            Page("Limpeza", subtitle: "Encontre o que ocupa espaço e revise os arquivos antes de mover para a Lixeira.",
                 symbol: "sparkles", accent: .cleanup) {
                HStack(spacing: 8) {
                    Button { showHistory.toggle() } label: {
                        Label("Histórico", systemImage: "clock.arrow.circlepath")
                    }
                    Button {
                        Task { await store.scan() }
                    } label: {
                        Label(store.lastScan == nil ? "Analisar o Mac" : "Analisar de novo", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Accent.cleanup.start)
                    .disabled(store.isScanning || store.isWorking)
                    .demoAnchor("cleanupScan")
                }
            } content: {
                diskCard
                PhotoDuplicatesView()
                AppCacheView()
                if let message = store.message {
                    Banner(text: message) { store.message = nil }
                    if store.needsFinderPermission {
                        HStack(spacing: 8) {
                            Button("Abrir Ajustes de Automação") { SystemSettings.open(.automation) }
                                .buttonStyle(.borderedProminent)
                            Button("Abrir a Lixeira no Finder") { NSWorkspace.shared.open(Scanner.trashURL) }
                        }
                    }
                }
                if let receipt = store.lastReceipt { receiptCard(receipt) }
                if showHistory { historyCard }
                if store.isScanning {
                    Card {
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            Text(store.scanStatus).foregroundStyle(.secondary)
                        }
                    }
                }
                if store.categories.isEmpty && !store.isScanning {
                    Card {
                        EmptyState(symbol: "sparkle.magnifyingglass",
                                   title: store.lastScan == nil ? "Pronto para analisar" : "Nada para limpar",
                                   message: store.lastScan == nil
                                       ? "A análise só lê o disco: nada é apagado até você escolher e confirmar."
                                       : "Não achei nada acima de 1 MB nas categorias conhecidas.")
                    }
                }
                ForEach(store.categories) { category in
                    CategoryCard(category: category, selection: $store.selection)
                }
                legend
            }

            if !store.selection.isEmpty {
                actionBar
            }
        }
        .task { await store.refreshTrashSize() }
        .confirmationDialog("Apagar \(store.selection.count) itens definitivamente?", isPresented: $confirmDelete) {
            Button("Apagar \(Fmt.disk(store.selectedSize)) para sempre", role: .destructive) {
                Task {
                    await store.deleteSelectedPermanently()
                    system.refreshDisk()
                }
            }
        } message: {
            Text("Não dá para desfazer. O HealthCheck vai medir a variação de espaço livre após a operação. Prefira “Mover para a Lixeira” se tiver dúvida.")
        }
        .confirmationDialog("Esvaziar a Lixeira?", isPresented: $confirmEmptyTrash) {
            Button(store.trashSize.map { "Esvaziar \(Fmt.disk($0))" } ?? "Esvaziar a Lixeira", role: .destructive) {
                Task {
                    await store.emptyTrash()
                    system.refreshDisk()
                }
            }
        } message: {
            Text("Tudo o que está na Lixeira — inclusive o que você jogou lá fora do HealthCheck — será apagado para sempre. Na primeira vez, o macOS pergunta se o HealthCheck pode controlar o Finder: clique em Permitir.")
        }
        .confirmationDialog("Restaurar \(unverified?.name ?? "")?", isPresented: Binding(
            get: { unverified != nil }, set: { if !$0 { unverified = nil } })) {
            Button("Restaurar mesmo assim") {
                if let record = unverified { store.restore(record, trustingPath: true) }
                unverified = nil
            }
        } message: {
            Text("Esta limpeza é de uma versão antiga e o app não consegue conferir se o item na Lixeira é o mesmo.")
        }
    }

    private var diskCard: some View {
        Card {
            HStack(spacing: 20) {
                RingGauge(value: system.disk.usedPercent, accent: .disk, lineWidth: 10, label: "usado", alert: diskAlert)
                    .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(Fmt.disk(system.disk.free)) livres").font(.title2.bold())
                    Text("\(Fmt.disk(system.disk.used)) usados de \(Fmt.disk(system.disk.total)). O Finder mostra \(Fmt.disk(system.disk.available)) disponíveis, contando o que o macOS pode liberar sozinho.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if store.totalFound > 0 {
                        Text("Encontrado para revisar: **\(Fmt.disk(store.totalFound))**").font(.callout)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Label(store.trashSize.map { "Lixeira: \(Fmt.disk($0))" } ?? "Lixeira", systemImage: "trash")
                        .font(.callout.weight(.semibold))
                    Button {
                        confirmEmptyTrash = true
                    } label: {
                        if store.isWorking { ProgressView().controlSize(.small) } else { Text("Esvaziar Lixeira…") }
                    }
                    .disabled(store.trashSize == 0 || store.isWorking || store.isScanning)
                    if store.trashSize == nil {
                        Text("O macOS não deixa ver o tamanho sem Acesso Total ao Disco. Esvaziar funciona mesmo assim.")
                            .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                            .frame(maxWidth: 230).fixedSize(horizontal: false, vertical: true)
                        Button("Permitir ver o tamanho") { SystemSettings.open(.fullDiskAccess) }
                            .buttonStyle(.link).font(.caption2)
                    } else {
                        Text("Mover para a Lixeira não libera espaço por si só.").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 16) {
            ForEach([Safety.safe, .review, .caution], id: \.self) { safety in
                HStack(spacing: 6) {
                    SafetyBadge(safety: safety)
                    Text(explanation(safety)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.top, 4)
    }

    private func explanation(_ safety: Safety) -> String {
        switch safety {
        case .safe: "recria sozinho"
        case .review: "dá para recuperar, com algum trabalho"
        case .caution: "pode ser arquivo seu"
        }
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Accent.cleanup.gradient)
            Text("\(store.selection.count) selecionados · **\(Fmt.disk(store.selectedSize))**")
            Button("Limpar seleção") { store.selection.removeAll() }.buttonStyle(.link)
            Spacer()
            Menu {
                Button("Apagar definitivamente…", role: .destructive) { confirmDelete = true }
            } label: {
                Label("Mais opções", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .help("Mais opções para os itens selecionados")
            .disabled(store.isWorking || store.isScanning)
            Button {
                Task { await store.moveSelectedToTrash() }
            } label: {
                Label("Mover para a Lixeira", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .tint(Accent.cleanup.start)
            .disabled(store.isWorking || store.isScanning)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func receiptCard(_ receipt: CleanupReceipt) -> some View {
        Card(title: "Resultado da limpeza", symbol: "list.bullet.clipboard", accent: .cleanup) {
            Text(receiptHeading(receipt))
                .font(.headline)
            ForEach(receipt.categories) { category in
                LabeledContent(category.title,
                    value: "\(category.count) \(category.count == 1 ? "item" : "itens") · \(Fmt.disk(category.estimate)) estimados")
                    .font(.callout)
            }
            if !receipt.failedNames.isEmpty {
                Text("\(receipt.failedNames.count) não processados: \(receipt.failedNames.prefix(4).joined(separator: ", "))")
                    .font(.callout).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if receipt.action == .trash {
                Text("Os itens movidos continuam na Lixeira. Confira o Histórico para restaurar os que o HealthCheck registrou.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            if let delta = receipt.diskChange {
                LabeledContent("Espaço livre medido", value: "\(Fmt.disk(receipt.diskBefore.free)) → \(Fmt.disk(receipt.diskAfter.free))")
                    .font(.callout.monospacedDigit())
                Text(delta == 0 ? "Nenhuma variação medida." :
                     "\(Fmt.disk(abs(delta))) \(delta > 0 ? "a mais" : "a menos") de espaço livre no volume do macOS.")
                    .font(.callout.weight(.medium))
                Text("É a variação do volume no intervalo, não o espaço atribuído à limpeza. Outros apps, snapshots e o macOS também podem alterar a leitura.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Não foi possível comparar o espaço livre antes e depois.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func receiptHeading(_ receipt: CleanupReceipt) -> String {
        switch receipt.action {
        case .emptyTrash: "O Finder confirmou o esvaziamento da Lixeira."
        case .trash: "\(receipt.processedCount) \(receipt.processedCount == 1 ? "item movido" : "itens movidos") para a Lixeira"
        case .delete: "\(receipt.processedCount) \(receipt.processedCount == 1 ? "item apagado" : "itens apagados")"
        }
    }

    private var historyCard: some View {
        Card(title: "Histórico", symbol: "clock.arrow.circlepath", accent: .cleanup) {
            if store.history.isEmpty {
                Text("Nada movido para a Lixeira pelo HealthCheck ainda.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(store.history.prefix(historyLimit)) { record in
                HStack(spacing: 10) {
                    Image(systemName: "doc").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(record.name).lineLimit(1)
                        Text("\(Fmt.shortPath(record.original)) · \(Fmt.relative(record.date))")
                            .font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Text(Fmt.disk(record.size)).font(.caption).monospacedDigit()
                    if record.restored {
                        Pill(text: "restaurado", color: .green)
                    } else {
                        switch record.restoreCheck {
                        case .ready: Button("Restaurar") { store.restore(record) }
                        case .unverified: Button("Restaurar…") { unverified = record }
                        case .otherItem, .gone: Pill(text: "Não está mais na Lixeira", color: .secondary)
                        }
                    }
                }
            }
            if store.history.count > historyLimit {
                Button("Mostrar mais (\(store.history.count - historyLimit))") { historyLimit += 100 }.buttonStyle(.link)
            }
            if !store.history.isEmpty {
                Button("Limpar histórico") { store.clearHistory() }.buttonStyle(.link)
            }
        }
    }
}

private struct CategoryCard: View {
    let category: CleanupCategory
    @Binding var selection: Set<String>
    @State private var expanded = false

    private var selectedCount: Int { category.items.filter { selection.contains($0.id) }.count }

    var body: some View {
        Card {
            HStack(spacing: 12) {
                Toggle("", isOn: Binding(
                    get: { selectedCount == category.items.count },
                    set: { on in
                        let ids = category.items.map(\.id)
                        if on { selection.formUnion(ids) } else { selection.subtract(ids) }
                    }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                IconBadge(symbol: category.symbol, accent: .cleanup, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(category.title).font(.headline)
                    Text(category.subtitle).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.disk(category.total)).font(.title3.weight(.semibold)).monospacedDigit()
                    Text(selectedCount > 0 ? "\(selectedCount) de \(category.items.count) marcados" : "\(category.items.count) itens")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    Label(expanded ? "Ocultar arquivos" : "Ver arquivos",
                          systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityHint(category.title)
            }
            if expanded {
                VStack(spacing: 0) {
                    ForEach(category.items) { item in
                        ItemRow(item: item, isOn: Binding(
                            get: { selection.contains(item.id) },
                            set: { if $0 { selection.insert(item.id) } else { selection.remove(item.id) } }))
                        if item.id != category.items.last?.id { Divider().opacity(0.35).padding(.leading, 30) }
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

private struct ItemRow: View {
    let item: CleanupItem
    @Binding var isOn: Bool
    @State private var unavailable = false

    var body: some View {
        HStack(spacing: 10) {
            Toggle("Selecionar \(item.name)", isOn: $isOn).toggleStyle(.checkbox).labelsHidden()
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(Fmt.shortPath(item.url.deletingLastPathComponent().path))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(item.url.path)
                if let detail = item.detail {
                    Text(detail)
                        .font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if let used = item.lastUsed {
                Text(Fmt.relative(used)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            SafetyBadge(safety: item.safety)
            Text(Fmt.disk(item.size)).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1)
            Button(action: reveal) {
                Label("Mostrar no Finder", systemImage: "folder")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .accessibilityLabel("Mostrar \(item.name) no Finder")
            .help("Seleciona o item na pasta real, sem abrir ou mover o arquivo")
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button("Mostrar no Finder", action: reveal)
            Button("Copiar caminho completo") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url.path, forType: .string)
            }
        }
        .alert("O item não está mais neste local", isPresented: $unavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Ele pode ter sido movido ou a pasta pode estar indisponível. Atualize a análise para localizar os itens atuais.")
        }
    }

    private func reveal() {
        guard item.url.isFileURL, FileManager.default.fileExists(atPath: item.url.path) else {
            unavailable = true
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }
}
