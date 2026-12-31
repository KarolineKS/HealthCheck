import SwiftUI
import Charts

/// CPU and memory over the last hours (one point per minute), with the swap underneath:
/// answers "has it been like this all day, or just now?".
struct LongHistoryCard: View {
    enum Metric: String, CaseIterable, Identifiable {
        case both = "CPU e memória", memory = "Memória e swap", temperature = "Temperatura", disk = "Espaço livre"
        var id: String { rawValue }
    }

    @Environment(SystemMonitor.self) private var system
    @State private var hours = 6
    @State var metric: Metric = .both

    private var points: [MinutePoint] {
        let since = Date().addingTimeInterval(-Double(hours) * 3600)
        let all = system.minutes.filter {
            $0.date >= since && $0.cpu.isFinite && $0.memory.isFinite &&
            $0.swapGB.isFinite && $0.diskFreeGB.isFinite
        }
        guard all.count > 240 else { return all }
        let step = all.count / 240 + 1
        return all.enumerated().filter { $0.offset % step == 0 }.map(\.element)
    }

    var body: some View {
        Card(title: "Nas últimas horas", symbol: "chart.xyaxis.line", accent: .cpu) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    metricPicker.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 12)
                    hoursPicker
                }
                VStack(alignment: .leading, spacing: 8) {
                    metricPicker
                    hoursPicker
                }
            }
            let data = points
            if data.count < 3 {
                Text("O HealthCheck guarda um ponto por minuto enquanto está aberto (mesmo só na barra de menus). Em alguns minutos o gráfico aparece aqui.")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                chart(data)
                Text(caption(data)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var metricPicker: some View {
        Picker("Métrica do histórico", selection: $metric) {
            ForEach(Metric.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 470)
    }

    private var hoursPicker: some View {
        Picker("Intervalo do histórico", selection: $hours) {
            Text("1 h").tag(1); Text("6 h").tag(6); Text("24 h").tag(24)
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 150)
    }

    @ViewBuilder private func chart(_ data: [MinutePoint]) -> some View {
        switch metric {
        case .both:
            Chart {
                ForEach(data) { p in
                    LineMark(x: .value("Hora", p.date), y: .value("%", PlotLayout.scaledValue(p.cpu, upperBound: 100)), series: .value("Série", "CPU"))
                        .foregroundStyle(by: .value("Série", "CPU")).interpolationMethod(.monotone)
                    LineMark(x: .value("Hora", p.date), y: .value("%", PlotLayout.scaledValue(p.memory, upperBound: 100)), series: .value("Série", "Memória"))
                        .foregroundStyle(by: .value("Série", "Memória")).interpolationMethod(.monotone)
                }
            }
            .chartForegroundStyleScale(["CPU": Color(hex: 0x2FBF8F), "Memória": Color(hex: 0x8B5CF6)])
            .chartYScale(domain: 0...100, range: .plotDimension(padding: 8))
            .modifier(HistoryPlotFrame())
            .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
        case .memory:
            let ramTotal = Double(system.memory.total) / 1_073_741_824
            let bound = PlotLayout.upperBound(nil, samples: [ramTotal] + data.map(\.swapGB))
            Chart {
                ForEach(data) { p in
                    let swap = PlotLayout.scaledValue(p.swapGB, upperBound: bound)
                    let ram = PlotLayout.scaledValue(p.memory, upperBound: 100) / 100 * ramTotal
                    AreaMark(x: .value("Hora", p.date), yStart: .value("Base", 0.0), yEnd: .value("GB", swap))
                        .foregroundStyle(Color(hex: 0xE8A33D).opacity(0.35))
                    LineMark(x: .value("Hora", p.date), y: .value("GB", swap), series: .value("Série", "Swap"))
                        .foregroundStyle(by: .value("Série", "Swap (GB no disco)"))
                    LineMark(x: .value("Hora", p.date), y: .value("GB", ram),
                             series: .value("Série", "RAM"))
                        .foregroundStyle(by: .value("Série", "RAM em uso (GB)"))
                }
            }
            .chartYScale(domain: 0...bound, range: .plotDimension(padding: 8))
            .modifier(HistoryPlotFrame())
            .chartForegroundStyleScale(["RAM em uso (GB)": Color(hex: 0x8B5CF6), "Swap (GB no disco)": Color(hex: 0xE8A33D)])
        case .temperature:
            let temps = data.filter { $0.temperature.map(PlotLayout.validTemperature) ?? false }
            if temps.count < 3 {
                Text("Este Mac não informa a temperatura em graus, ou o HealthCheck ainda está juntando os pontos.")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Chart {
                    RuleMark(y: .value("Quente", 95)).foregroundStyle(Color(hex: 0xE5534B).opacity(0.4))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .annotation(position: .top, alignment: .leading) { Text("95 °C").font(.caption2).foregroundStyle(.secondary) }
                    ForEach(temps) { p in
                        LineMark(x: .value("Hora", p.date), y: .value("°C", p.temperature ?? 0))
                            .foregroundStyle(Color(hex: 0xE5534B)).interpolationMethod(.monotone)
                    }
                }
                .chartYScale(domain: PlotLayout.temperatureDomain(temps.compactMap(\.temperature)), range: .plotDimension(padding: 8))
                .modifier(HistoryPlotFrame())
            }
        case .disk:
            let bound = max(10, PlotLayout.upperBound(nil, samples: data.map(\.diskFreeGB)))
            Chart(data) { p in
                let free = PlotLayout.scaledValue(p.diskFreeGB, upperBound: bound)
                AreaMark(x: .value("Hora", p.date), yStart: .value("Base", 0.0), yEnd: .value("GB livres", free))
                    .foregroundStyle(LinearGradient(colors: [Color(hex: 0x38BDF8).opacity(0.4), .clear], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Hora", p.date), y: .value("GB livres", free)).foregroundStyle(Color(hex: 0x38BDF8))
            }
            .chartYScale(domain: 0...bound, range: .plotDimension(padding: 8))
            .modifier(HistoryPlotFrame())
        }
    }

    private func caption(_ data: [MinutePoint]) -> String {
        switch metric {
        case .both:
            let busy = data.filter { $0.cpu > 70 }.count
            let avg = data.map(\.cpu).reduce(0, +) / Double(data.count)
            return busy > 10 ? "A CPU passou \(busy) minutos acima de 70% nesse período. Média: \(Int(avg))%."
                             : "CPU tranquila na maior parte do tempo (média \(Int(avg))%). Picos curtos são normais."
        case .memory:
            let first = data.first?.swapGB ?? 0, last = data.last?.swapGB ?? 0
            if last - first > 1 { return String(format: "O swap cresceu %.1f GB nesse período: a RAM ficou curta em algum momento.", last - first) }
            return last > 2 ? "O swap está alto mas estável: faltou RAM antes e o macOS ainda não devolveu (diminui aos poucos; reiniciar zera)."
                            : "Swap baixo: a RAM está dando conta."
        case .temperature:
            let temps = data.compactMap(\.temperature).filter(PlotLayout.validTemperature)
            guard let peak = temps.max() else { return "" }
            let hot = temps.filter { $0 >= 95 }.count
            return hot > 10 ? "Passou \(hot) minutos acima de 95 °C (pico \(Int(peak)) °C). Vale ver o que estava pesado na CPU nesse horário."
                            : "Pico de \(Int(peak)) °C. Chips Apple aguentam 100 °C sob carga; o que importa é não ficar quente parado."
        case .disk:
            let first = data.first?.diskFreeGB ?? 0, last = data.last?.diskFreeGB ?? 0
            if first - last > 2 { return String(format: "Teu disco perdeu %.0f GB livres nesse período. Algo está gravando muito (downloads, Docker, caches).", first - last) }
            return "Espaço livre estável nesse período."
        }
    }
}

private struct HistoryPlotFrame: ViewModifier {
    func body(content: Content) -> some View {
        content
            .chartXScale(range: .plotDimension(padding: 14))
            .chartPlotStyle { $0.clipped() }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 190)
            .clipped()
    }
}
