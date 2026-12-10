import SwiftUI

struct GlossaryView: View {
    @Binding var selection: Pane
    @State private var query = ""
    @State private var topic: Glossary.Topic?
    @State private var open: Glossary.Term?
    @FocusState private var searching: Bool

    var body: some View {
        let order = Glossary.Topic.allCases
        let found = Glossary.search(query).filter { topic == nil || $0.topic == topic }
            .enumerated().sorted { (order.firstIndex(of: $0.element.topic)!, $0.offset) < (order.firstIndex(of: $1.element.topic)!, $1.offset) }
            .map(\.element)
        Page("Glossário", subtitle: "Toque numa palavra para entender o que ela quer dizer e o que fazer com ela.",
             symbol: "character.book.closed", accent: .overview) {
            content(found)
        }
        .onAppear { searching = !DemoDirector.isActive }
        .onChange(of: DemoDirector.shared.openTerm) { _, name in open = Glossary.terms.first { $0.name == name } }
    }

    @ViewBuilder private func content(_ found: [Glossary.Term]) -> some View {
        searchField
        topicChips
        if found.isEmpty {
            emptyState
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                ForEach(found) { term in tile(term) }
            }
        }
    }

    // MARK: Search and filters

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Buscar uma palavra, como swap, cache ou kernel_task", text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($searching)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Limpar busca")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(searching ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1)))
    }

    private var topicChips: some View {
        FlowLayout(spacing: 8) {
            Group {
                chip(nil, "Tudo", "square.grid.2x2", Color(hex: 0x0B6B63), count: Glossary.terms.count)
                ForEach(Glossary.Topic.allCases, id: \.self) { item in
                    chip(item, item.rawValue, Self.symbol(item), Self.color(item),
                         count: Glossary.terms.filter { $0.topic == item }.count)
                }
            }
        }
    }

    private func chip(_ value: Glossary.Topic?, _ title: String, _ symbol: String, _ color: Color, count: Int) -> some View {
        let selected = topic == value
        return Button { topic = value } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.caption)
                Text(title)
                Text("\(count)").font(.caption).foregroundStyle(selected ? .white.opacity(0.8) : .secondary)
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(selected ? .white : .primary)
            .background(selected ? color : Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            DocMascot().frame(width: 48, height: 48)
            Text("Não achei “\(query)” no glossário").font(.headline)
            Text("O Doc pode explicar qualquer palavra, com as leituras do teu Mac.").foregroundStyle(.secondary)
            Button("Perguntar ao Doc o que é “\(query)”") { ask("O que é \(query)?") }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: Tiles and detail

    private func tile(_ term: Glossary.Term) -> some View {
        let color = Self.color(term.topic)
        return Button { open = term } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: Self.symbol(term.topic))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 32, height: 32)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(term.name).font(.headline).multilineTextAlignment(.leading)
                    Text(term.meaning).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(open == term ? color.opacity(0.7) : Color.primary.opacity(0.08), lineWidth: open == term ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .demoAnchor("term:" + term.name)
        .popover(isPresented: Binding(get: { open == term }, set: { if !$0 { open = nil } }), arrowEdge: .bottom) {
            detail(term)
        }
    }

    private func detail(_ term: Glossary.Term) -> some View {
        let color = Self.color(term.topic)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: Self.symbol(term.topic))
                    .foregroundStyle(color)
                    .frame(width: 30, height: 30)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 1) {
                    Text(term.name).font(.title3.weight(.semibold))
                    Text(term.topic.rawValue).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(term.meaning).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                Label("Na prática", systemImage: "lightbulb.fill").font(.caption.weight(.semibold)).foregroundStyle(color)
                Text(term.inPractice).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                if let pane = term.pane {
                    Button {
                        open = nil
                        selection = pane
                    } label: { Label("Abrir \(pane.title)", systemImage: pane.symbol) }
                        .buttonStyle(.borderedProminent)
                }
                Button { ask("Me explica \(term.name) olhando o meu Mac.") } label: {
                    Label("Perguntar ao Doc", systemImage: "triangle")
                }
            }
        }
        .padding(18)
        .frame(width: 360)
    }

    private func ask(_ question: String) {
        open = nil
        TriInbox.shared.pending = question
        selection = .tri
    }

    // MARK: Topic style

    static func symbol(_ topic: Glossary.Topic) -> String {
        switch topic {
        case .basics: "cpu"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .heat: "thermometer.medium"
        case .apps: "square.stack.3d.up"
        case .developer: "chevron.left.forwardslash.chevron.right"
        case .app: "heart.text.square"
        }
    }

    static func color(_ topic: Glossary.Topic) -> Color {
        switch topic {
        case .basics: Color(hex: 0x3B82F6)
        case .memory: Color(hex: 0x8B5CF6)
        case .disk: Color(hex: 0x10B981)
        case .heat: Color(hex: 0xF97316)
        case .apps: Color(hex: 0x64748B)
        case .developer: Color(hex: 0x6366F1)
        case .app: Color(hex: 0x16A47A)
        }
    }
}

/// Lays children out left to right and wraps to a new line when the row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        var current: (items: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.items.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.items.isEmpty {
                rows.append(current)
                current = ([index], size.width, size.height)
            } else {
                current = (current.items + [index], needed, max(current.height, size.height))
            }
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}
