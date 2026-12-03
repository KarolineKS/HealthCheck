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

    var body: some View {
        Card(title: "Revisar fotos", symbol: "photo.on.rectangle.angled", accent: .cleanup) {
            Text("Encontre cópias exatas ou compare fotos parecidas em uma pasta tua. Nada é movido, apagado ou enviado.")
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
            ForEach(Array(report.groups.prefix(30).enumerated()), id: \.element.id) { index, group in
                duplicateGroup(group, index: index)
            }
            if report.groups.count > 30 {
                Text("Mostrando os 30 maiores grupos. Escolha uma subpasta pra revisar os demais.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func duplicateGroup(_ group: PhotoDuplicateGroup, index: Int) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(group.files.prefix(40), id: \.self) { file in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.lastPathComponent).font(.callout).lineLimit(1)
                            Text(Fmt.shortPath(file.deletingLastPathComponent().path))
                                .font(.caption).foregroundStyle(.secondary).truncationMode(.middle).lineLimit(1)
                        }
                        Spacer()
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
                    Text("\(Fmt.disk(Int64(group.fileSize))) por arquivo")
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
