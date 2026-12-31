import SwiftUI

/// "What ate my disk since yesterday?": what grew and what shrank, folder by folder.
struct WhatChangedCard: View {
    @Binding var selection: Pane
    @State private var history = SpaceHistory.shared
    @State private var span = SpaceHistory.Span.day

    var body: some View {
        Card(title: "O que mudou no disco", symbol: "clock.arrow.2.circlepath", accent: .disk) {
            Picker("Período", selection: $span) {
                ForEach(SpaceHistory.Span.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            if let change = history.change(span) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(change.headline).font(.title3.weight(.semibold))
                    Text("Desde \(SpaceChange.moment(change.since))").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(change.items.prefix(6)) { row($0) }
                if abs(change.elsewhere) >= SpaceChange.worthShowing {
                    HStack {
                        Text("Lugares que o HealthCheck não mede").foregroundStyle(.secondary)
                        Spacer()
                        Text(SpaceChange.signed(change.elsewhere)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
                if change.items.isEmpty {
                    Text("Nenhuma pasta medida mudou mais de 300 MB.").font(.callout).foregroundStyle(.secondary)
                }
                Button("Perguntar ao Doc o que fazer") {
                    TriInbox.shared.pending = "O que mudou no meu disco e o que eu faço?"
                    selection = .tri
                }
                .buttonStyle(.link)
            } else {
                Text(waiting).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var waiting: String {
        guard let first = history.snapshots.first else {
            return "Estou medindo as pastas pela primeira vez. Depois disso, comparo e mostro o que cresceu e o que diminuiu."
        }
        return span == .day
            ? "Primeira medição: \(SpaceChange.moment(first.date)). Daqui a umas 2 horas já dá para comparar."
            : "Primeira medição: \(SpaceChange.moment(first.date)). A comparação de 7 dias aparece quando houver uma semana de medições."
    }

    private func row(_ item: SpaceChange.Item) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.delta > 0 ? "arrow.up.right" : "arrow.down.right")
                .foregroundStyle(item.delta > 0 ? Color(hex: 0xE8A33D) : Color(hex: 0x2FBF8F)).frame(width: 18)
                .accessibilityLabel(item.delta > 0 ? "Cresceu" : "Diminuiu")
            Text(item.name).lineLimit(1)
            Spacer(minLength: 8)
            Text(SpaceChange.signed(item.delta)).font(.callout.weight(.semibold)).monospacedDigit()
            if let path = item.path {
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help("Mostrar no Finder").accessibilityLabel("Mostrar \(item.name) no Finder")
            }
        }
        .font(.callout)
    }
}
