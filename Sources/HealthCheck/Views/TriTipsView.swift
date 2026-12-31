import SwiftUI

struct TriTipsView: View {
    @Binding var selection: Pane
    @Environment(SystemMonitor.self) private var system

    private struct Habit: Identifiable {
        let title: String
        let body: String
        let source: String
        var id: String { title }
    }

    private let habits: [Habit] = [
        .init(title: "Cuida da bateria sem ficar contando porcentagem",
              body: "Procura Carregamento Otimizado em Ajustes do Sistema → Bateria → Saúde da Bateria. Quando disponível, o Mac aprende a tua rotina e pode adiar a carga completa. É diferente do Modo Pouca Energia, que ajuda na autonomia da carga atual.",
              source: "https://support.apple.com/pt-br/102338"),
        .init(title: "Ventilação primeiro",
              body: "Em tarefas pesadas, usa o Mac numa superfície firme e deixa as saídas de ar livres. Cama e cobertor atrapalham a ventilação. Evita usar ou carregar em ambientes muito quentes.",
              source: "https://support.apple.com/pt-br/102336"),
        .init(title: "RAM cheia não é motivo pra fechar tudo",
              body: "Olha a pressão de memória, não só a porcentagem em uso. Pressão normal significa que o macOS está gerenciando a RAM de forma eficiente.",
              source: "https://support.apple.com/en-ca/guide/activity-monitor/actmntr34865/mac"),
        .init(title: "O disco pede revisão, não faxina às cegas",
              body: "Começa por arquivos grandes que tu conhece, como instaladores antigos em Downloads. Dados do Sistema não é uma pasta única nem uma lista de coisas descartáveis.",
              source: "https://support.apple.com/pt-br/102624")
    ]

    var body: some View {
        let observations = TriTips.observations(disk: system.disk, memory: system.memory.pressure,
                                               sustainedMemory: system.attention.sustainedMemoryPressure,
                                               thermal: system.thermal, battery: system.battery)
        Page("Dicas do Doc", subtitle: "Entende o que teu Mac está mostrando e o que vale fazer.",
             symbol: "lightbulb", accent: .overview) {
            Label("Só leitura", systemImage: "lock.shield")
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
        } content: {
            section("No teu Mac", detail: "Com base nas leituras locais. Muda conforme o Mac muda.")
            if observations.isEmpty {
                Card {
                    Text("Sem dicas específicas a partir das leituras atuais.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                ForEach(observations) { item in observationCard(item) }
            }

            section("Boas práticas", detail: "Orientações gerais, não alertas sobre o teu Mac.")
            Card {
                ForEach(habits) { habit in
                    if habit.id != habits.first?.id { Divider().opacity(0.65) }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(habit.title).font(.headline)
                        Text(habit.body)
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let source = URL(string: habit.source) {
                            Link("Referência da Apple", destination: source).font(.caption)
                                .accessibilityLabel("Referência da Apple: \(habit.title)")
                        }
                    }
                    .padding(.vertical, 3)
                }
            }

            section("Conectar", detail: "Para quem usa outros assistentes de IA.")
            AgentConnectCard()
        }
    }

    private func section(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func observationCard(_ item: TriTips.Observation) -> some View {
        let destination = pane(for: item.id)
        return Card(title: item.title, symbol: destination.symbol, accent: destination.accent) {
            Text(item.evidence).font(.callout.weight(.medium)).monospacedDigit()
            Text(item.recommendation)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { selection = destination } label: {
                Label(destination.title, systemImage: "arrow.right")
            }
            .buttonStyle(.link)
            .accessibilityLabel("Ver \(destination.title)")
        }
    }

    private func pane(for topic: TriTips.Observation.Topic) -> Pane {
        switch topic {
        case .thermal: .temperature
        case .storage: .spaceCheck
        case .memory: .memory
        case .battery: .battery
        }
    }
}
