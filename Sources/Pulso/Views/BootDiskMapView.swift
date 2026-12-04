import SwiftUI

struct BootDiskMapView: View {
    let usage: BootDiskUsage?
    let loaded: Bool
    @State private var selection: String?

    private struct Slice: Identifiable {
        let id: BootDiskUsage.Category
        let title: String
        let caption: String
        let symbol: String
        let color: Color
        let bytes: Int64
    }

    var body: some View {
        Card(title: "Como o disco está dividido", symbol: "chart.bar.xaxis", accent: .disk) {
            if let usage {
                let slices = slices(for: usage)
                HStack {
                    Text("Disco de inicialização").font(.headline)
                    Spacer(minLength: 8)
                    Text(Fmt.disk(usage.capacity)).monospacedDigit().foregroundStyle(.secondary)
                }
                DiskTreemap(items: slices.map { .init(id: $0.id.rawValue, title: $0.title, bytes: $0.bytes, color: $0.color) },
                            selected: selection, height: 150) { id in
                    selection = selection == id ? nil : id
                }
                ForEach(slices) { slice in
                    Button {
                        selection = selection == slice.id.rawValue ? nil : slice.id.rawValue
                    } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: slice.symbol)
                            .foregroundStyle(slice.color)
                            .frame(width: 19)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(slice.title).font(.callout.weight(.semibold))
                            Text(slice.caption).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 10)
                        Text(Fmt.disk(slice.bytes))
                            .font(.callout.weight(.medium)).monospacedDigit()
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(4)
                    .background(selection == slice.id.rawValue ? slice.color.opacity(0.14) : .clear,
                                in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                }
                Label("‘Dados do Sistema’ nos Ajustes é outra categoria. O mapa abaixo mede pastas dentro dos dados; não some os dois.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if loaded {
                Label("Não foi possível separar os volumes APFS nesta leitura. O total e o espaço livre continuam acima; o mapa de pastas ainda pode ser usado.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView("Lendo os volumes do disco…").controlSize(.small)
            }
        }
    }

    private func slices(for usage: BootDiskUsage) -> [Slice] {
        let metadata: [(BootDiskUsage.Category, String, String, String, UInt32)] = [
            (.system, "macOS", "Arquivos do sistema e apps que já vêm com ele. Não é espaço para limpar.", "apple.logo", 0x608BEE),
            (.support, "Suporte do macOS", "Inicialização, recuperação, atualizações e espaço de swap, conforme os volumes encontrados.", "lock.shield", 0xB58BEF),
            (.data, "Apps e dados", "Apps instalados, teus arquivos e também dados de apps e do sistema. Não é tudo removível.", "folder", 0x29AB9F),
            (.other, "Outros volumes", "Volumes que não foram classificados como sistema, suporte ou dados.", "internaldrive", 0xCF9050),
            (.unattributed, "Uso não atribuído", "Parte ocupada que o APFS não discriminou por volume. Não é uma indicação de lixo.", "questionmark.circle", 0xA8A8B2),
            (.free, "Espaço livre", "Ainda não alocado no contêiner. O Finder pode incluir espaço recuperável.", "square.dashed", 0x777E8C)
        ]
        return metadata.compactMap { id, title, caption, symbol, tint in
            guard let bytes = usage.amounts[id], bytes > 0 || id == .free else { return nil }
            return Slice(id: id, title: title, caption: caption, symbol: symbol, color: Color(hex: tint), bytes: bytes)
        }
    }
}
