import SwiftUI

struct GlossaryView: View {
    @Binding var selection: Pane
    @State private var query = ""

    var body: some View {
        let found = Glossary.search(query)
        Page("Glossário", subtitle: "O que quer dizer cada palavra que aparece no HealthCheck, sem tecniquês.",
             symbol: "character.book.closed", accent: .overview) {
            TextField("Buscar um termo, como swap ou cache", text: $query)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
        } content: {
            if found.isEmpty {
                Card {
                    Text("Nada com “\(query)”. Tenta outra palavra ou pergunta ao Doc.")
                        .foregroundStyle(.secondary)
                    Button("Perguntar ao Doc o que é “\(query)”") {
                        TriInbox.shared.pending = "O que é \(query)?"
                        selection = .tri
                    }
                }
            }
            ForEach(Glossary.Topic.allCases, id: \.self) { topic in
                let terms = found.filter { $0.topic == topic }
                if !terms.isEmpty {
                    Card(title: topic.rawValue, symbol: symbol(topic), accent: .overview) {
                        ForEach(Array(terms.enumerated()), id: \.element.id) { index, term in
                            if index > 0 { Divider().opacity(0.5) }
                            row(term)
                        }
                    }
                }
            }
        }
    }

    private func row(_ term: Glossary.Term) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(term.name).font(.headline)
            Text(term.meaning).fixedSize(horizontal: false, vertical: true)
            Label(term.inPractice, systemImage: "lightbulb")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let pane = term.pane {
                Button {
                    selection = pane
                } label: {
                    Label("Ver em \(pane.title)", systemImage: "arrow.right")
                }
                .buttonStyle(.link)
                .font(.callout)
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func symbol(_ topic: Glossary.Topic) -> String {
        switch topic {
        case .basics: "cpu"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .heat: "thermometer.medium"
        case .apps: "square.stack.3d.up"
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .app: "triangle"
        }
    }
}
