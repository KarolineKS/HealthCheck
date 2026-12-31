import SwiftUI

struct PhotoSimilarityResults: View {
    let report: PhotoSimilarityReport

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().opacity(0.55)
            Text("\(report.matches.count) pares sugeridos · \(report.compared) imagens comparadas")
                .font(.callout.weight(.semibold))
            if report.partial || report.skipped > 0 {
                Label(report.partial
                      ? "Análise parcial. Escolha uma subpasta pra comparar mais imagens."
                      : "Algumas entradas ficaram de fora: \(report.skipped) indisponíveis ou incompatíveis.",
                      systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if report.matches.isEmpty {
                Text(report.compared < 2
                     ? "São necessárias pelo menos duas imagens locais compatíveis."
                     : "Nenhum par foi sugerido nas imagens comparadas.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(Array(report.matches.prefix(20).enumerated()), id: \.element.id) { index, match in
                VStack(alignment: .leading, spacing: 7) {
                    Text("Sugestão \(index + 1) · revise as duas imagens")
                        .font(.callout.weight(.semibold))
                    HStack(alignment: .top, spacing: 12) {
                        preview(match.first)
                        preview(match.second)
                    }
                }
                .padding(9)
                .background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 10))
            }
            if report.matches.count > 20 {
                Text("Mostrando os 20 pares mais próximos.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func preview(_ candidate: PhotoSimilarityReport.Candidate) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(decorative: candidate.preview, scale: 1, orientation: .up)
                .resizable().scaledToFit()
                .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 126)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            Text(candidate.url.lastPathComponent).font(.caption.weight(.medium)).lineLimit(1)
            Text(Fmt.shortPath(candidate.url.deletingLastPathComponent().path))
                .font(.caption2).foregroundStyle(.secondary).truncationMode(.middle).lineLimit(1)
            Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([candidate.url]) }
                .buttonStyle(.link)
                .accessibilityLabel("Mostrar \(candidate.url.lastPathComponent) no Finder")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
