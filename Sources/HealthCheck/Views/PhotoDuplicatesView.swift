import SwiftUI
import UniformTypeIdentifiers

struct PhotoDuplicatesView: View {
    enum Mode: String, CaseIterable, Identifiable, Sendable {
        case exact = "Cópias exatas"
        case similar = "Fotos parecidas"
        var id: Self { self }
        var detail: String {
            switch self {
            case .exact: "Mesmo conteúdo, byte por byte. Nomes e pastas podem ser diferentes."
            case .similar: "O Apple Vision sugere pares pela aparência. Parecido não significa que pode apagar."
            }
        }
    }

    @State private var pickingFolder = false
    @State private var folder: URL?
    @State private var mode: Mode = .exact
    @State private var scan: Task<Void, Never>?
    @State private var request: UUID?
    @State private var exactReport: PhotoDuplicateReport?
    @State private var similarReport: PhotoSimilarityReport?
    @State private var error: String?
    @State private var cancelled = false
    @State private var keepers: [String: URL] = [:]
    @State private var confirmTrash: [PhotoDuplicateGroup]?
    @State private var trashing = false
    @State private var lastTrash: PhotoDuplicateCleaner.Outcome?
    @State private var collapsed: Set<String> = []

    var body: some View {
        Card(title: "Revisar fotos", symbol: "photo.on.rectangle.angled", accent: .cleanup) {
            Text("Encontre cópias exatas ou compare fotos parecidas em uma pasta tua. Nada sai do lugar sem tu confirmar, e o que tu tirar vai para a Lixeira.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button {
                    pickingFolder = true
                } label: {
                    Label(folder == nil ? "Escolher pasta…" : "Trocar pasta…", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .disabled(scan != nil)
                .demoAnchor("photoPick")
                if let folder {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(folder.lastPathComponent.isEmpty ? folder.path : folder.lastPathComponent)
                            .font(.callout.weight(.medium))
                        Text(Fmt.shortPath(folder.path))
                            .font(.caption2).foregroundStyle(.secondary).truncationMode(.middle)
                    }
                    .lineLimit(1)
                }
                Spacer()
            }

            Picker("Tipo de análise", selection: $mode) {
                ForEach(Mode.allCases) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .demoAnchor("photoMode")
            .disabled(scan != nil)
            .onChange(of: mode) { _, _ in
                error = nil
                cancelled = false
            }

            Text(mode.detail).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let folder, !pickingFolder {
                if scan != nil {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(mode == .exact ? "Conferindo o conteúdo das fotos…" : "Comparando a aparência das fotos…")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancelar") { cancel(showMessage: true) }.buttonStyle(.link)
                    }
                } else {
                    HStack {
                        Button(error == nil ? runLabel : "Tentar de novo") { start(folder, mode: mode) }
                            .buttonStyle(.borderedProminent)
                        if cancelled {
                            Text("Análise cancelada. Nenhum arquivo mudou.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let error { Text(error).font(.callout).foregroundStyle(.secondary) }
                    if error == nil {
                        switch mode {
                        case .exact:
                            if let exactReport { exactResults(exactReport) }
                        case .similar:
                            if let similarReport { PhotoSimilarityResults(report: similarReport) }
                        }
                    }
                }
            } else if let error {
                Text(error).font(.callout).foregroundStyle(.secondary)
            }

            DisclosureGroup("Escopo e limites") {
                Text(mode == .exact
                     ? "Inclui subpastas visíveis. Ignora pacotes, links, itens ocultos e não baixados. Até 12 mil entradas e 1 GiB de leitura."
                     : "Compara até 96 imagens locais de até 16 MiB cada. Ignora pacotes, links, itens ocultos e não baixados. Grupos de arquivos idênticos ficam na aba Cópias exatas.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            .font(.caption)
        }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case let .success(selection):
                folder = selection
                exactReport = nil
                similarReport = nil
                start(selection, mode: mode)
            case let .failure(failure):
                error = failure.localizedDescription
            }
        }
        .onDisappear { cancel() }
        .onChange(of: DemoDirector.shared.photoRuns) { _, _ in
            guard let sample = DemoDirector.shared.photoFolder else { return }
            folder = sample
            mode = DemoDirector.shared.photoMode
            start(sample, mode: mode)
        }
        .onChange(of: scan == nil) { _, idle in DemoDirector.shared.photoBusy = !idle }
        .task {
            // Screen captures only: `--capturar … --fotos <pasta>` opens a sample folder.
            let args = CommandLine.arguments
            if folder == nil, args.contains("--capturar"), let i = args.firstIndex(of: "--fotos"), i + 1 < args.count {
                let sample = URL(fileURLWithPath: args[i + 1], isDirectory: true)
                folder = sample
                start(sample, mode: .exact)
            }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirmTrash != nil }, set: { if !$0 { confirmTrash = nil } }),
                            titleVisibility: .visible) {
            Button("Mover para a Lixeira", role: .destructive) {
                if let groups = confirmTrash { trash(groups) }
                confirmTrash = nil
            }
            Button("Cancelar", role: .cancel) { confirmTrash = nil }
        } message: {
            Text("Em cada grupo fica a foto marcada. Antes de mover, o HealthCheck confere de novo, byte a byte, que cada cópia é idêntica a ela. Dá para desfazer logo depois ou recuperar na Lixeira.")
        }
    }

    private func keeper(for group: PhotoDuplicateGroup) -> URL? {
        if let chosen = keepers[group.id], group.files.contains(chosen) { return chosen }
        return PhotoDuplicateCleaner.suggestedKeeper(group.files)
    }

    private func copies(_ groups: [PhotoDuplicateGroup]) -> (count: Int, bytes: Int64) {
        groups.reduce((0, 0)) { ($0.0 + $1.files.count - 1, $0.1 + Int64($1.fileSize) * Int64($1.files.count - 1)) }
    }

    private var confirmTitle: String {
        let total = copies(confirmTrash ?? [])
        return total.count == 1 ? "Mover 1 cópia para a Lixeira?" : "Mover \(total.count) cópias para a Lixeira?"
    }

    /// What is on the screen, and so what the buttons act on: nobody confirms files they can't see.
    static func shown(_ groups: [PhotoDuplicateGroup]) -> [PhotoDuplicateGroup] {
        groups.prefix(30).map { PhotoDuplicateGroup(id: $0.id, fileSize: $0.fileSize, files: Array($0.files.prefix(40)), preview: $0.preview) }
    }

    private func bulkTrashBar(_ groups: [PhotoDuplicateGroup]) -> some View {
        let total = copies(groups)
        return HStack(spacing: 12) {
            Image(systemName: "photo.stack").font(.title2).foregroundStyle(Accent.cleanup.start)
            VStack(alignment: .leading, spacing: 2) {
                Text(total.count == 1 ? "1 cópia sobrando" : "\(total.count) cópias sobrando")
                    .font(.callout.weight(.semibold))
                Text("Fica uma de cada (a marcada com ✓). Libera \(Fmt.disk(total.bytes)).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if trashing { ProgressView().controlSize(.small) }
            Button {
                confirmTrash = groups
            } label: {
                Label("Apagar as cópias", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(trashing)
        }
        .padding(12)
        .background(Accent.cleanup.start.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func trashReceipt(_ outcome: PhotoDuplicateCleaner.Outcome) -> some View {
        HStack(spacing: 10) {
            Image(systemName: outcome.moved.isEmpty ? "exclamationmark.circle" : "checkmark.circle.fill")
                .foregroundStyle(outcome.moved.isEmpty ? Color.orange : Color.green)
            VStack(alignment: .leading, spacing: 2) {
                Text(outcome.moved.isEmpty ? "Nenhuma cópia foi movida"
                     : "\(outcome.moved.count) \(outcome.moved.count == 1 ? "cópia foi" : "cópias foram") para a Lixeira · \(Fmt.disk(outcome.bytes)) liberados")
                    .font(.callout.weight(.semibold))
                if !outcome.skipped.isEmpty {
                    Text("\(outcome.skipped.count) ficaram no lugar porque mudaram desde a análise ou não puderam ser movidas.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !outcome.moved.isEmpty {
                Button("Desfazer") { undo(outcome) }
                Button("Abrir Lixeira") {
                    NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                }
                .buttonStyle(.link)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    private func trash(_ groups: [PhotoDuplicateGroup]) {
        let plan = groups.compactMap { group in keeper(for: group).map { ($0, group.files) } }
        trashing = true
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                plan.reduce(into: PhotoDuplicateCleaner.Outcome()) { total, item in
                    let result = PhotoDuplicateCleaner.trashCopies(keeping: item.0, copies: item.1)
                    total.moved += result.moved
                    total.skipped += result.skipped
                }
            }.value
            trashing = false
            lastTrash = outcome
            removeFromReport(Set(outcome.moved.map(\.original)))
        }
    }

    private func undo(_ outcome: PhotoDuplicateCleaner.Outcome) {
        PhotoDuplicateCleaner.undo(outcome.moved)
        lastTrash = nil
        if let folder { start(folder, mode: .exact) }
    }

    private func removeFromReport(_ gone: Set<URL>) {
        guard let report = exactReport, !gone.isEmpty else { return }
        let groups = report.groups.compactMap { group -> PhotoDuplicateGroup? in
            let left = group.files.filter { !gone.contains($0) }
            guard left.count > 1 else { return nil }
            return PhotoDuplicateGroup(id: group.id, fileSize: group.fileSize, files: left, preview: group.preview)
        }
        exactReport = PhotoDuplicateReport(groups: groups, eligible: report.eligible - gone.count, checked: report.checked,
                                           skipped: report.skipped, reachedLimit: report.reachedLimit)
    }

    private var hasResult: Bool {
        switch mode {
        case .exact: exactReport != nil
        case .similar: similarReport != nil
        }
    }

    private var runLabel: String {
        if hasResult { return "Analisar de novo" }
        return mode == .exact ? "Procurar cópias exatas" : "Comparar fotos parecidas"
    }

    private func exactResults(_ report: PhotoDuplicateReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().opacity(0.55)
            Text("\(report.groups.count) grupos confirmados · \(report.eligible) fotos elegíveis")
                .font(.callout.weight(.semibold))
            if report.reachedLimit || report.skipped > 0 {
                Label(report.reachedLimit
                      ? "Análise parcial: atingiu o limite. Escolha uma subpasta pra conferir o restante."
                      : "Análise parcial: \(report.skipped) entradas indisponíveis ou sem permissão.",
                    systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if report.groups.isEmpty {
                Text(report.eligible == 0
                     ? "Nenhuma foto local compatível encontrada nesta pasta."
                     : "Nenhuma cópia exata confirmada nas fotos analisadas. Se as fotos só parecem iguais, compare pela outra aba.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if report.checked > 0 {
                Text("\(report.checked) arquivos de tamanhos iguais conferidos pelo conteúdo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let lastTrash { trashReceipt(lastTrash) }
            if !report.groups.isEmpty { bulkTrashBar(Self.shown(report.groups)) }
            ForEach(Array(Self.shown(report.groups).enumerated()), id: \.element.id) { index, group in
                duplicateGroup(group, index: index)
            }
            if report.groups.count > 30 {
                Text("Mostrando os 30 maiores grupos. Escolha uma subpasta pra revisar os demais.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func duplicateGroup(_ group: PhotoDuplicateGroup, index: Int) -> some View {
        // The first three groups start open so the keep/trash marks are visible right away.
        DisclosureGroup(isExpanded: Binding(get: { index < 3 ? !collapsed.contains(group.id) : collapsed.contains(group.id) },
                                            set: { open in
                                                if (index < 3) != open { collapsed.insert(group.id) } else { collapsed.remove(group.id) }
                                            })) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(group.files.prefix(40), id: \.self) { file in
                    let keep = keeper(for: group) == file
                    HStack {
                        Button {
                            keepers[group.id] = file
                        } label: {
                            Image(systemName: keep ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(keep ? Color.green : Color.secondary)
                                .font(.title3)
                        }
                        .buttonStyle(.plain)
                        .help(keep ? "Esta fica" : "Manter esta no lugar das outras")
                        .accessibilityLabel(keep ? "\(file.lastPathComponent) fica" : "Manter \(file.lastPathComponent)")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.lastPathComponent).font(.callout).lineLimit(1)
                            Text(Fmt.shortPath(file.deletingLastPathComponent().path))
                                .font(.caption).foregroundStyle(.secondary).truncationMode(.middle).lineLimit(1)
                        }
                        Spacer()
                        Text(keep ? "Fica" : "Vai para a Lixeira")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(keep ? Color.green : Color.secondary)
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([file])
                        } label: {
                            Label("Finder", systemImage: "folder")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Mostrar \(file.lastPathComponent) no Finder")
                    }
                }
                if group.files.count > 40 {
                    Text("Mostrando 40 arquivos. Escolha uma subpasta pra revisar os demais.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button {
                    confirmTrash = [group]
                } label: {
                    Label(group.files.count == 2 ? "Mover a cópia deste grupo para a Lixeira" : "Mover as \(group.files.count - 1) cópias deste grupo para a Lixeira", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(trashing)
                .padding(.top, 4)
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 10) {
                Group {
                    if let image = group.preview {
                        Image(decorative: image, scale: 1, orientation: .up)
                            .resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 52, height: 42)
                .background(.quaternary.opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Grupo \(index + 1) · \(group.files.count) arquivos idênticos")
                        .font(.callout.weight(.semibold))
                    Text("\(Fmt.disk(Int64(group.fileSize))) por arquivo · fica \(keeper(for: group)?.lastPathComponent ?? "—")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(9)
        .background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 10))
    }

    private enum Result: Sendable {
        case exact(PhotoDuplicateReport)
        case similar(PhotoSimilarityReport)
    }

    private func start(_ folder: URL, mode: Mode) {
        error = nil
        keepers = [:]
        cancelled = false
        let token = UUID()
        request = token
        scan = Task {
            let worker = Task.detached(priority: .utility) { () throws -> Result in
                switch mode {
                case .exact: return .exact(try PhotoDuplicateScanner.scan(folder))
                case .similar: return .similar(try PhotoSimilarityScanner.scan(folder))
                }
            }
            defer { if request == token { scan = nil; request = nil } }
            do {
                let output = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                                   onCancel: { worker.cancel() })
                guard request == token, !Task.isCancelled else { return }
                switch output {
                case let .exact(report): exactReport = report
                case let .similar(report): similarReport = report
                }
            } catch is CancellationError {
            } catch let failure {
                if request == token && !Task.isCancelled { error = failure.localizedDescription }
            }
        }
    }

    private func cancel(showMessage: Bool = false) {
        if scan != nil { cancelled = showMessage }
        scan?.cancel()
        scan = nil
        request = nil
    }
}
