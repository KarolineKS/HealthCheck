import SwiftUI
import Charts

// MARK: - Theme

struct Accent {
    let start: Color
    let end: Color

    var gradient: LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static let cpu = Accent(start: Color(hex: 0x3B82F6), end: Color(hex: 0x06B6D4))
    static let memory = Accent(start: Color(hex: 0x8B5CF6), end: Color(hex: 0xEC4899))
    static let gpu = Accent(start: Color(hex: 0xF97316), end: Color(hex: 0xFACC15))
    static let disk = Accent(start: Color(hex: 0x10B981), end: Color(hex: 0x84CC16))
    static let network = Accent(start: Color(hex: 0x14B8A6), end: Color(hex: 0x0EA5E9))
    static let ports = Accent(start: Color(hex: 0x6366F1), end: Color(hex: 0xA855F7))
    static let processes = Accent(start: Color(hex: 0x64748B), end: Color(hex: 0x94A3B8))
    static let docker = Accent(start: Color(hex: 0x1D63ED), end: Color(hex: 0x38BDF8))
    static let cleanup = Accent(start: Color(hex: 0xF43F5E), end: Color(hex: 0xF59E0B))
    static let overview = Accent(start: Color(hex: 0x0EA5E9), end: Color(hex: 0x8B5CF6))
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    /// Green → yellow → red as a load climbs.
    static func load(_ percent: Double) -> Color {
        switch percent {
        case ..<60: Color(hex: 0x10B981)
        case ..<85: Color(hex: 0xF59E0B)
        default: Color(hex: 0xEF4444)
        }
    }
}

extension Safety {
    var color: Color {
        switch self {
        case .safe: Color(hex: 0x10B981)
        case .review: Color(hex: 0xF59E0B)
        case .caution: Color(hex: 0xEF4444)
        }
    }

    var symbol: String {
        switch self {
        case .safe: "checkmark.shield.fill"
        case .review: "eye.fill"
        case .caution: "exclamationmark.triangle.fill"
        }
    }
}

// MARK: - Layout

struct Page<Content: View>: View {
    let title: String
    let subtitle: String
    let symbol: String
    let accent: Accent
    @ViewBuilder var trailing: () -> AnyView
    @ViewBuilder var content: () -> Content

    init(_ title: String, subtitle: String, symbol: String, accent: Accent,
         @ViewBuilder trailing: @escaping () -> some View = { EmptyView() },
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.accent = accent
        self.trailing = { AnyView(trailing()) }
        self.content = content
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 14) {
                    IconBadge(symbol: symbol, accent: accent, size: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 26, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    trailing()
                }
                content()
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            .frame(maxWidth: 1260)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct IconBadge: View {
    let symbol: String
    let accent: Accent
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(accent.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

struct Card<Content: View>: View {
    var title: String?
    var symbol: String?
    var accent: Accent?
    var padding: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 8) {
                    if let symbol {
                        Image(systemName: symbol)
                            .foregroundStyle(accent?.gradient ?? Accent.overview.gradient)
                            .font(.callout.weight(.semibold))
                    }
                    Text(title).font(.headline)
                }
            }
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07))
        )
    }
}

// MARK: - Gauges & tiles

struct RingGauge: View {
    let value: Double
    let accent: Accent
    var lineWidth: CGFloat = 12
    var label: String?
    /// Replaces the accent when the value itself is a warning.
    var alert: Color?

    var body: some View {
        ZStack {
            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: value.isFinite ? min(max(value / 100, 0), 1) : 0)
                .stroke(
                    AngularGradient(colors: alert.map { [$0, $0] } ?? [accent.start, accent.end, accent.start], center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .padding(lineWidth / 2)
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.6), value: value)
            VStack(spacing: 0) {
                Text(Fmt.percent(value))
                    .font(.system(size: lineWidth * 1.9, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if let label {
                    Text(label).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct GaugeCard: View {
    let title: String
    let value: Double
    let detail: String
    let symbol: String
    let accent: Accent
    var action: (() -> Void)?

    var body: some View {
        Button {
            action?()
        } label: {
            Card {
                HStack(spacing: 16) {
                    RingGauge(value: value, accent: accent, lineWidth: 10)
                        .frame(width: 84, height: 84)
                    VStack(alignment: .leading, spacing: 6) {
                        Label(title, systemImage: symbol)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct StatTile: View {
    let title: String
    let value: String
    var detail: String?
    var symbol: String
    var accent: Accent
    var tint: Color?

    var body: some View {
        Card(padding: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Text(value)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tint ?? .primary)
                        .contentTransition(.numericText())
                    if let detail {
                        Text(detail).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: symbol)
                    .foregroundStyle(accent.gradient)
                    .font(.title3)
            }
        }
    }
}

struct SafetyBadge: View {
    let safety: Safety

    var body: some View {
        Label(safety.label, systemImage: safety.symbol)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(safety.color.opacity(0.15), in: Capsule())
            .foregroundStyle(safety.color)
    }
}

struct Pill: View {
    let text: String
    var color: Color = .secondary
    var symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
        .foregroundStyle(color)
    }
}

/// A horizontal bar split into colored parts, with a legend underneath.
struct SegmentBar: View {
    struct Segment: Identifiable {
        let label: String
        let value: Double
        let color: Color
        var detail: String?
        var id: String { label }
    }

    let segments: [Segment]
    var height: CGFloat = 14
    var showLegend = true

    var body: some View {
        let visible = segments.filter { $0.value.isFinite && $0.value > 0 }
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                let gap = min(2, geometry.size.width / CGFloat(max(1, visible.count)))
                let widths = PlotLayout.segmentWidths(visible.map(\.value), available: geometry.size.width, gap: gap)
                HStack(spacing: gap) {
                    ForEach(Array(zip(visible, widths)), id: \.0.id) { pair in
                        Rectangle().fill(pair.0.color.gradient).frame(width: pair.1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
                .animation(.smooth, value: widths)
                .accessibilityHidden(true)
            }
            .frame(height: height)

            if showLegend {
                FlowRow(spacing: 14) {
                    ForEach(segments) { segment in
                        HStack(spacing: 6) {
                            Circle().fill(segment.color).frame(width: 8, height: 8)
                            Text(segment.label).font(.caption).foregroundStyle(.secondary)
                            if let detail = segment.detail {
                                Text(detail).font(.caption.weight(.semibold)).monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }
}

/// Lays children out left to right, wrapping onto new lines.
struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let natural = view.sizeThatFits(.unspecified)
            let size = natural.width > width ? view.sizeThatFits(.init(width: width, height: nil)) : natural
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing / 2
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let natural = view.sizeThatFits(.unspecified)
            let size = natural.width > bounds.width ? view.sizeThatFits(.init(width: bounds.width, height: nil)) : natural
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing / 2
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Charts

enum PlotLayout {
    static func meterWidth(_ fraction: Double, available: CGFloat, minimum: CGFloat = 0) -> CGFloat {
        guard available.isFinite, available > 0, fraction.isFinite, fraction > 0 else { return 0 }
        return min(available, max(minimum, available * min(1, fraction)))
    }

    static func temperatureDomain(_ samples: [Double]) -> ClosedRange<Double> {
        let valid = samples.filter(validTemperature)
        let low = min(30, (valid.min() ?? 35) - 5)
        let high = max(110, (valid.max() ?? 105) + 5)
        return (floor(low / 10) * 10)...(ceil(high / 10) * 10)
    }

    static func validTemperature(_ value: Double) -> Bool {
        value.isFinite && (-50...150).contains(value)
    }

    static func sparklineDomain(_ values: [Double], tracksLevel: Bool) -> ClosedRange<Double> {
        guard tracksLevel else { return 0...100 }
        let valid = values.filter { $0.isFinite && $0 >= 0 }
        guard let minimum = valid.min(), let maximum = valid.max(), maximum > 0 else { return 0...1 }
        let upper = maximum <= Double.greatestFiniteMagnitude / 2 ? max(1, 1.1 * maximum) : maximum
        return (0.9 * minimum)...upper
    }

    static func scaledValue(_ value: Double, upperBound: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(upperBound, max(0, value))
    }

    static func upperBound(_ limit: Double?, samples: [Double]) -> Double {
        if let limit, limit.isFinite, limit > 0 { return limit }
        let peak = samples.filter { $0.isFinite && $0 > 0 }.max() ?? 0
        guard peak > 0 else { return 1 }
        let paddedPeak = peak <= 1e15 ? max(1, peak * 1.08) : peak
        guard paddedPeak < 1e15 else { return paddedPeak }
        let magnitude = pow(10, floor(log10(paddedPeak)))
        return ([1.0, 2, 2.5, 5, 10].first { $0 * magnitude >= paddedPeak } ?? 10) * magnitude
    }

    static func segmentWidths(_ values: [Double], available: CGFloat, gap: CGFloat) -> [CGFloat] {
        guard available.isFinite, !values.isEmpty else { return [] }
        let usable = max(0, available - gap * CGFloat(values.count - 1))
        let scale = values.max() ?? 0
        guard scale > 0 else { return values.map { _ in 0 } }
        let normalized = values.map { $0 / scale }
        let total = normalized.reduce(0, +)
        return normalized.map { usable * ($0 / total) }
    }
}

struct LiveChart: View {
    struct Series: Identifiable {
        let name: String
        let samples: [Sample]
        let accent: Accent
        var id: String { name }
    }

    let series: [Series]
    var maxValue: Double? = 100
    var format: (Double) -> String = { Fmt.percent($0) }

    var body: some View {
        let bound = PlotLayout.upperBound(maxValue, samples: series.flatMap { $0.samples.map(\.value) })
        let validCount = series.map { $0.samples.lazy.filter { $0.value.isFinite }.count }.max() ?? 0
        Group {
            if validCount < 2 {
                Label("Coletando as primeiras amostras…", systemImage: "waveform")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary.opacity(0.23), in: RoundedRectangle(cornerRadius: 10))
            } else {
                Chart {
                    ForEach(series) { line in
                        ForEach(line.samples.filter { $0.value.isFinite }) { sample in
                            let level = PlotLayout.scaledValue(sample.value, upperBound: bound)
                            AreaMark(x: .value("Hora", sample.date), yStart: .value("Base", 0.0),
                                     yEnd: .value(line.name, level), series: .value("Série", line.name))
                                .foregroundStyle(LinearGradient(colors: [line.accent.start.opacity(0.19), .clear],
                                                              startPoint: .top, endPoint: .bottom))
                                .interpolationMethod(.linear)
                            LineMark(x: .value("Hora", sample.date), y: .value(line.name, level),
                                     series: .value("Série", line.name))
                                .foregroundStyle(line.accent.start)
                                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                                .interpolationMethod(.linear)
                        }
                    }
                }
                .chartYScale(domain: 0...bound, range: .plotDimension(padding: 4))
                .chartXScale(range: .plotDimension(padding: 3))
                .chartPlotStyle { plot in
                    plot.background(Color.primary.opacity(0.025))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [0, bound * 0.5, bound]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.65, dash: [2, 4]))
                          .foregroundStyle(Color.secondary.opacity(0.34))
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(format(number))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .chartLegend(.hidden)
                .padding(.vertical, 6)
                .padding(.trailing, 3)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .clipped()
            }
        }
    }
}

struct ChartLegend: View {
    let items: [(String, Accent, String)]

    var body: some View {
        FlowRow(spacing: 15) {
            ForEach(items, id: \.0) { name, accent, value in
                HStack(spacing: 6) {
                    Circle().fill(accent.start).frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    Text(value).font(.caption.weight(.semibold)).monospacedDigit()
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Process rows

struct ProcessRow: View {
    let process: ProcInfo
    var value: String
    var valueColor: Color = .primary
    var onQuit: (() -> Void)?
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: IconCache.icon(for: process))
                .resizable()
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(process.name).lineLimit(1)
                    if let info = ProcessGlossary.explain(process.name) { GlossaryButton(name: process.name, info: info) }
                }
                Text("PID \(process.pid) · \(process.user)").font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            Text(value)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(valueColor)
            if let onQuit, process.canQuit {
                Button { confirming = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Encerrar \(process.name)")
                .accessibilityLabel("Encerrar \(process.name)")
                .confirmationDialog("Encerrar \(process.name)?", isPresented: $confirming) {
                    Button("Encerrar", role: .destructive, action: onQuit)
                    Button("Cancelar", role: .cancel) {}
                } message: {
                    Text(process.isApp ? "O app fecha normalmente; se houver algo não salvo, ele pergunta antes."
                         : "É um processo sem janela: ele para na hora e o app que o usa pode ser afetado.")
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(.tertiary)
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(30)
    }
}

/// A quiet inline status for the result of an action, not a confirmation.
struct Banner: View {
    let text: String
    var symbol = "info.circle"
    var color: Color = .secondary
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.callout.weight(.medium))
                .foregroundStyle(color)
                .padding(.top, 2)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dispensar aviso")
            .help("Dispensar aviso")
        }
        .padding(11)
        .background(.quaternary.opacity(0.23), in: RoundedRectangle(cornerRadius: 9))
    }
}

/// "What is this process?" — a small popover with a plain-language explanation.
struct GlossaryButton: View {
    let name: String
    let info: ProcessGlossary.Entry
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            Image(systemName: "questionmark.circle").font(.caption).foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help("O que é \(name)?")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(name).font(.headline)
                Text(info.what).font(.callout)
                Label(info.tip, systemImage: "lightbulb").font(.callout).foregroundStyle(.secondary)
            }
            .padding(14).frame(width: 300, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
