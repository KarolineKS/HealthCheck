import SwiftUI
import AppKit

struct StorageMapView: View {
    @State private var rows: [StorageMapScanner.Row]?
    @State private var selected: String?
    @State private var job: Task<Void, Never>?

    private let colors: [Color] = [
        Color(hex: 0x37B9C7), Color(hex: 0x7E91FC), Color(hex: 0xAB7FEF), Color(hex: 0xEC9A62),
        Color(hex: 0x4AC38F), Color(hex: 0xEA789E), Color(hex: 0x80A9D5), Color(hex: 0xC7A251)
    ]

    var body: some View {
        Card(title: "Mapa de pastas", symbol: "square.split.2x2", accent: .overview) {
            HStack {
                Text("Descubra quais pastas pesam mais e abra os maiores itens no Finder.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                if job != nil {
                    ProgressView().controlSize(.small).accessibilityLabel("Medindo pastas")
                    Button("Cancelar", action: cancel)
                } else {
                    Button(action: start) {
                        Label(rows == nil ? "Medir pastas" : "Medir de novo", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            if let rows {
                map(rows)
            } else {
                Label("Mesa, Downloads, Documentos, Imagens, Filmes, Música, Projetos e Aplicativos.",
                      systemImage: "folder")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Text("O mapa compara somente os arquivos locais medidos; não é a ocupação total do volume. Sistema, pastas ocultas, iCloud e bibliotecas de fotos ficam fora. Arquivos APFS que compartilham blocos podem aparecer separadamente.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear(perform: cancel)
    }

    @ViewBuilder private func map(_ rows: [StorageMapScanner.Row]) -> some View {
        let measured = rows.filter { $0.bytes > 0 }
        let sum = measured.reduce(0.0) { $0 + Double($1.bytes) }
        let largest = measured.first?.bytes ?? 1
        if sum > 0 {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Entre as pastas medidas")
                        .font(.caption).foregroundStyle(.secondary)
                    if let first = measured.first {
                        Text("\(first.target.title) ocupa mais")
                            .font(.title3.weight(.semibold))
                    }
                }
                Spacer()
                Text(Fmt.disk(Int64(min(sum, Double(Int64.max - (1 << 12))))))
                    .font(.title3.weight(.medium)).monospacedDigit()
                    .accessibilityLabel("Total dos arquivos medidos")
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(measured) { row in
                        let width = geo.size.width * Double(row.bytes) / sum
                        Rectangle()
                            .fill(color(row.id).gradient)
                            .frame(width: width)
                            .overlay {
                                if width >= 90 {
                                    Text(row.target.title).font(.caption2.weight(.bold))
                                        .lineLimit(1).padding(.horizontal, 4)
                                        .foregroundStyle(.black.opacity(0.83))
                                }
                            }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            .frame(height: 30)
            .accessibilityHidden(true)
        } else {
            Text("Nenhum arquivo local com espaço alocado pôde ser medido nessa leitura.")
                .font(.callout).foregroundStyle(.secondary)
        }
        ForEach(rows) { row in
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    selected = selected == row.id ? nil : row.id
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: row.target.icon)
                            .foregroundStyle(color(row.id))
                            .frame(width: 19)
                        Text(row.target.title).font(.callout.weight(.semibold))
                        Spacer(minLength: 8)
                        if row.truncated || row.skipped > 0 {
                            Text("Parcial").foregroundStyle(.secondary).font(.caption)
                        }
                        Text(row.unavailable ? "Não medido" :
                             row.files == 0 ? "Sem leitura de arquivos" : Fmt.disk(row.bytes))
                            .font(.caption.monospacedDigit().weight(.medium))
                        Image(systemName: selected == row.id ? "chevron.up" : "chevron.down")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.target.title)
                .accessibilityValue((row.unavailable || row.files == 0) ? "Sem leitura de arquivos" :
                    Fmt.disk(row.bytes) + ((row.truncated || row.skipped > 0) ? ", leitura parcial" : ""))
                if row.bytes > 0 {
                    GeometryReader { geo in
                        Capsule().fill(.quaternary)
                            .overlay(alignment: .leading) {
                                Capsule().fill(color(row.id))
                                    .frame(width: geo.size.width * Double(row.bytes) / Double(largest))
                            }
                    }
                    .frame(height: 5)
                    .accessibilityHidden(true)
                }
                if selected == row.id { details(row) }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder private func details(_ row: StorageMapScanner.Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if row.unavailable {
                Text("Pasta ausente, protegida ou indisponível localmente.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                if row.truncated || row.skipped > 0 {
                    Text("Leitura parcial: o limite da coleta ou itens fora do escopo impediram a medição completa.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(row.branches) { branch in
                    HStack(spacing: 8) {
                        Text(branch.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Fmt.disk(branch.bytes)).monospacedDigit().foregroundStyle(.secondary)
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([branch.url])
                        } label: {
                            Image(systemName: "arrow.up.forward.app")
                        }
                        .buttonStyle(.borderless)
                        .help("Mostrar no Finder")
                        .accessibilityLabel("Mostrar \(branch.url.lastPathComponent) no Finder")
                    }
                    .font(.caption)
                }
                Button("Abrir pasta no Finder") { NSWorkspace.shared.open(row.target.url) }
                    .buttonStyle(.link)
            }
        }
        .padding(.top, 4)
        .padding(.leading, 27)
    }

    private func color(_ id: String) -> Color {
        let order = ["Desktop", "Downloads", "Documents", "Pictures", "Movies", "Music", "Developer", "Applications"]
        return colors[order.firstIndex(of: id) ?? 0]
    }

    private func start() {
        guard job == nil else { return }
        let targets = StorageMapScanner.targets()
        job = Task { @MainActor in
            let worker = Task.detached(priority: .utility) { try StorageMapScanner.scan(targets) }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            if case .success(let snapshot) = result { rows = snapshot }
            job = nil
        }
    }

    private func cancel() {
        job?.cancel()
        job = nil
    }
}
