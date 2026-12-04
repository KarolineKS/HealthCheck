import SwiftUI

/// Balanced binary partition: child's rectangle area is proportional to its bytes.
enum DiskTreemapLayout {
    struct Weight: Equatable {
        let id: String
        let value: Double
    }
    struct Tile: Equatable {
        let id: String
        let rect: CGRect
    }

    static func tiles(_ weights: [Weight], in bounds: CGRect) -> [Tile] {
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return [] }
        let positive = weights.filter { $0.value.isFinite && $0.value > 0 }
            .sorted { $0.value == $1.value ? $0.id < $1.id : $0.value > $1.value }
        guard let peak = positive.first?.value else { return [] }
        let scaled = positive.map { Weight(id: $0.id, value: $0.value / peak) }.filter { $0.value > 0 }
        return partition(scaled[...], in: bounds)
    }

    private static func partition(_ weights: ArraySlice<Weight>, in bounds: CGRect) -> [Tile] {
        guard let first = weights.first else { return [] }
        if weights.count == 1 { return [Tile(id: first.id, rect: bounds)] }
        let sum = weights.reduce(0) { $0 + $1.value }
        var split = weights.startIndex + 1
        var leading = first.value
        while split < weights.endIndex - 1 {
            let next = leading + weights[split].value
            guard abs(next - sum / 2) < abs(leading - sum / 2) else { break }
            leading = next
            split += 1
        }
        let ratio = min(1, max(0, leading / sum))
        var firstRect = bounds, secondRect = bounds
        if bounds.width >= bounds.height {
            let edge = bounds.width * ratio
            firstRect.size.width = edge
            secondRect.origin.x += edge
            secondRect.size.width -= edge
        } else {
            let edge = bounds.height * ratio
            firstRect.size.height = edge
            secondRect.origin.y += edge
            secondRect.size.height -= edge
        }
        return partition(weights[..<split], in: firstRect) + partition(weights[split...], in: secondRect)
    }
}

struct DiskTreemap: View {
    struct Item: Identifiable {
        let id: String
        let title: String
        let bytes: Int64
        let color: Color
    }

    let items: [Item]
    var selected: String?
    var height: CGFloat = 178
    let onSelect: (String) -> Void

    var body: some View {
        GeometryReader { geometry in
            let tiles = DiskTreemapLayout.tiles(items.map { .init(id: $0.id, value: Double($0.bytes)) },
                                               in: CGRect(origin: .zero, size: geometry.size))
            ZStack(alignment: .topLeading) {
                Color.primary.opacity(0.10)
                ForEach(tiles, id: \.id) { tile in
                    if let item = items.first(where: { $0.id == tile.id }), tile.rect.width > 0, tile.rect.height > 0 {
                        block(item, tile: tile)
                            .offset(x: tile.rect.minX, y: tile.rect.minY)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mapa proporcional de espaço no disco")
    }

    private func block(_ item: Item, tile: DiskTreemapLayout.Tile) -> some View {
        let width = tile.rect.width, height = tile.rect.height
        return Button { onSelect(item.id) } label: {
            ZStack(alignment: .topLeading) {
                Rectangle().fill(item.color.gradient)
                Rectangle().fill(Color.black.opacity(0.34))
                if width >= 82, height >= 26 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.caption.weight(.semibold)).lineLimit(1)
                        if height >= 46 {
                            Text(Fmt.disk(item.bytes)).font(.caption2.monospacedDigit()).lineLimit(1)
                        }
                    }
                    .padding(width > 110 ? 9 : 5)
                    .foregroundStyle(.white)
                }
            }
            .frame(width: width, height: height)
            .overlay {
                Rectangle().strokeBorder(selected == item.id ? Color.white : Color.primary.opacity(0.20),
                                         lineWidth: selected == item.id ? 2 : 0.75)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .clipped()
        }
        .buttonStyle(.plain)
        .help("\(item.title): \(Fmt.disk(item.bytes))")
        .accessibilityLabel(item.title)
        .accessibilityValue(Fmt.disk(item.bytes))
        .accessibilityAddTraits(selected == item.id ? .isSelected : [])
    }
}
