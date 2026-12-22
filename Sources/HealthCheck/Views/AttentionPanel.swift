import SwiftUI

struct AttentionItem: Identifiable {
    enum Severity: Int {
        case info, warning, critical

        var color: Color {
            switch self {
            case .info: Color.accentColor
            case .warning: .orange
            case .critical: .red
            }
        }

        var label: String {
            switch self {
            case .info: "Informativo"
            case .warning: "Atenção"
            case .critical: "Prioridade alta"
            }
        }
    }

    let id: String
    let severity: Severity
    let title: String
    let evidence: String
    let icon: String
    let button: String
    let pane: Pane
}

/// One calm panel instead of stacking full-width, tinted banners.
struct AttentionPanel: View {
    let entries: [AttentionItem]
    let onOpen: (Pane) -> Void

    var body: some View {
        let ordered = entries.sorted { lhs, rhs in
            lhs.severity == rhs.severity ? lhs.id < rhs.id : lhs.severity.rawValue > rhs.severity.rawValue
        }
        return Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 9) {
                    Image(systemName: ordered.isEmpty ? "checkmark.shield" : "bell")
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                    Text("Central de atenção")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(ordered.isEmpty ? "Sem avisos" : "\(ordered.count) \(ordered.count == 1 ? "aviso" : "avisos")")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 13)
                .padding(.horizontal, 16)

                if ordered.isEmpty {
                    Divider().opacity(0.5).padding(.horizontal, 16)
                    Text("Sem alertas de disco, memória ou temperatura nesta leitura.")
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.vertical, 13)
                }
                ForEach(ordered) { item in
                    Divider().opacity(0.5).padding(.horizontal, 16)
                    row(item)
                }
            }
        }
    }

    private func row(_ item: AttentionItem) -> some View {
        HStack(alignment: .center, spacing: 11) {
            Image(systemName: item.icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(item.severity.color)
                .frame(width: 32, height: 32)
                .background(item.severity.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(item.severity.label)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.callout.weight(.semibold))
                Text(item.evidence)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 14)
            Button {
                onOpen(item.pane)
            } label: {
                HStack(spacing: 6) {
                    Text(item.button)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
