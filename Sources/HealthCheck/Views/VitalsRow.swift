import SwiftUI
import Charts

/// Four vital signs with a live sparkline each: the "monitor" strip at the top of the overview.
struct VitalsRow: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        let memory = system.memory
        let disk = system.disk
        let diskLevel = AttentionRules.diskLevel(capacity: disk.total, free: disk.free)
        HStack(spacing: 10) {
            VitalTile(title: "CPU", value: Fmt.percent(system.cpu.total),
                      note: system.cpu.total < 60 ? "tranquila" : system.cpu.total < 85 ? "ocupada" : "bem ocupada",
                      level: system.cpu.total >= 85 ? .warning : .good,
                      samples: system.cpuHistory.map(\.value), color: Color(hex: 0x2FBF8F))
            VitalTile(title: "Memória", value: memory.pressure == .normal ? "OK" : memory.pressure.label,
                      note: "\(Fmt.memory(memory.used)) em uso" + (memory.swapUsed > 0 ? " · \(Fmt.memory(memory.swapUsed)) swap" : ""),
                      level: memory.pressure == .critical ? .critical : memory.pressure == .warning || memory.swapUsed > 4_000_000_000 ? .warning : .good,
                      samples: system.memoryHistory.map(\.value), color: Color(hex: 0x8B5CF6))
            temperatureTile
            VitalTile(title: "Disco", value: Fmt.disk(disk.free),
                      note: diskLevel == .critical ? "livres · quase cheio" : diskLevel == .low ? "livres · pouco" : "livres",
                      level: diskLevel == .critical ? .critical : diskLevel == .low ? .warning : .good,
                      samples: system.minutes.suffix(120).map(\.diskFreeGB), color: Color(hex: 0x38BDF8))
            if let battery = system.battery, let charge = battery.charge {
                VitalTile(title: "Bateria", value: Fmt.percent(charge),
                          note: battery.isCharging == true ? "carregando" : battery.source == .battery ? "na bateria" : "na tomada",
                          level: charge < 15 && battery.source == .battery ? .warning : .good,
                          samples: [], color: Color(hex: 0xE8A33D))
            } else {
                VitalTile(title: "GPU", value: Fmt.percent(system.gpu.utilization), note: "uso agora", level: .good,
                          samples: system.gpuHistory.map(\.value), color: Color(hex: 0xE8A33D))
            }
        }
    }
}

extension VitalsRow {
    /// Real degrees when the chip sensors can be read; otherwise the macOS thermal level.
    var temperatureTile: VitalTile {
        let state = system.thermal
        let level: VitalTile.Level = state == .critical ? .critical : state == .serious ? .warning : .good
        if let t = system.cpuTemperature?.hottest {
            let note: String
            switch t {
            case ..<60: note = "fria"
            case ..<85: note = "normal em uso"
            case ..<100: note = state == .nominal || state == .fair ? "quente, mas normal sob carga" : "quente: reduzindo velocidade"
            default: note = "muito quente"
            }
            return VitalTile(title: "Temperatura", value: String(format: "%.0f °C", t), note: note,
                             level: t >= 100 ? .critical : level, samples: system.temperatureHistory.map(\.value),
                             color: Color(hex: 0xE5534B), domain: 30...110)
        }
        return VitalTile(title: "Temperatura", value: state.label, note: "nível térmico do macOS", level: level,
                         samples: [], color: Color(hex: 0xE5534B))
    }
}

struct VitalTile: View {
    enum Level { case good, warning, critical }
    let title: String
    let value: String
    let note: String
    let level: Level
    let samples: [Double]
    let color: Color
    var domain: ClosedRange<Double>? = nil

    private var levelColor: Color {
        switch level {
        case .good: Color(hex: 0x2FBF8F)
        case .warning: Color(hex: 0xE8A33D)
        case .critical: Color(hex: 0xE5534B)
        }
    }

    var body: some View {
        let valid = samples.filter(\.isFinite)
        let domain = PlotLayout.sparklineDomain(valid, tracksLevel: title == "Disco")
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(levelColor).frame(width: 7, height: 7)
                Text(title.uppercased()).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.72)
            }
            Text(value).font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if valid.count > 2 {
                Chart(Array(valid.enumerated()), id: \.offset) { item in
                    let y = min(domain.upperBound, max(domain.lowerBound, item.element))
                    AreaMark(x: .value("t", item.offset), yStart: .value("Base", domain.lowerBound), yEnd: .value("v", y))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("t", item.offset), y: .value("v", y))
                        .foregroundStyle(color).interpolationMethod(.monotone)
                }
                .chartXAxis(.hidden).chartYAxis(.hidden)
                .chartYScale(domain: domain, range: .plotDimension(padding: 2))
                .chartXScale(range: .plotDimension(padding: 1))
                .chartPlotStyle { $0.clipped() }
                .frame(height: 34)
                .clipped()
            } else {
                Spacer().frame(height: 34)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06)))
    }
}
