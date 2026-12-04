import SwiftUI

struct BatteryView: View {
    @Environment(SystemMonitor.self) private var system
    @State private var comparisonStart: PowerComparison.Window?
    @State private var comparisonEnd: PowerComparison.Window?
    @State private var comparisonRepeat: PowerComparison.Window?
    @State private var comparisonRepeatStarted: Date?
    private let accent = Accent(start: Color(hex: 0x36B8A0), end: Color(hex: 0x79D69A))

    var body: some View {
        Page("Bateria", subtitle: "Carga, autonomia e consumo medido na bateria.",
             symbol: "battery.100percent", accent: accent) {
            if let reading = system.battery {
                summary(reading)
                SleepCard()
                AppEnergyPanel(accent: accent)
                compareConsumption
                HStack(alignment: .top, spacing: 12) {
                    StatTile(title: "Fonte de energia", value: reading.source.label, detail: reading.status,
                             symbol: "powerplug", accent: accent)
                    StatTile(title: reading.estimateLabel, value: reading.minutes.map(formatMinutes) ?? "—",
                             detail: "Estimativa do macOS", symbol: "clock", accent: accent)
                    StatTile(title: "Saúde da bateria", value: reading.maximumCapacityPercent.map { "\($0)%" } ?? (reading.health ?? "Sem leitura"),
                             detail: healthLabel(reading), symbol: "heart.text.square", accent: accent)
                }
                chart(title: "Carga recente", symbol: "chart.line.uptrend.xyaxis", name: "Carga",
                      samples: system.batteryHistory.percentage, bound: 100, format: { Fmt.percent($0) })
                if reading.source == .battery && reading.isCharging == false {
                    chart(title: "Consumo recente na bateria", symbol: "bolt", name: "Descarga",
                          samples: system.batteryHistory.watts, bound: nil, format: wattsLabel)
                }
            } else {
                Card {
                    EmptyState(symbol: "battery.0percent", title: "Bateria interna não disponível",
                               message: "O macOS não retornou uma bateria interna neste Mac. Nobreaks e acessórios não entram neste painel.")
                }
            }
        }
    }

    private func healthLabel(_ reading: BatteryReading) -> String {
        var items: [String] = []
        if reading.maximumCapacityPercent != nil { items.append("Capacidade máxima") }
        if let health = reading.health { items.append(health) }
        if let cycles = reading.cycleCount { items.append("\(cycles) ciclos") }
        return items.isEmpty ? "O macOS ainda não forneceu a leitura de saúde" : items.joined(separator: " · ")
    }

    private var compareConsumption: some View {
        let samples = system.batteryHistory.watts
        let current = PowerComparison.recent(samples)
        let start = comparisonStart
        let reference = start.flatMap { reading in
            comparisonEnd != nil || samples.contains(where: { $0.date == reading.end }) ? reading : nil
        }
        let liveAfter = reference.flatMap { PowerComparison.recent(samples, after: $0.end) }
        let after = comparisonEnd ?? liveAfter
        let repeatReading = comparisonRepeatStarted.flatMap {
            PowerComparison.recent(samples, after: $0)
        }
        return Card(title: "O que mudou no consumo?", symbol: "bolt.badge.clock", accent: accent) {
            Text("Guarde uma referência e mude uma coisa por vez: diminua o brilho ou pause uma tarefa que tu conhece. O HealthCheck compara a descarga total do Mac, não o consumo de cada app.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let reference {
                Label("Antes: \(wattsLabel(reference.watts))", systemImage: "bookmark")
                    .font(.callout).monospacedDigit()
                if let after {
                    Text("\(comparisonEnd == nil ? "Depois (prévia)" : "Depois (guardado)"): \(wattsLabel(after.watts)) · \(comparisonLabel(before: reference, after: after))")
                        .font(.callout.weight(.semibold)).monospacedDigit()
                    if comparisonEnd == nil {
                        Button("Guardar leitura de depois") { comparisonEnd = after }
                            .buttonStyle(.bordered)
                    } else if let comparisonRepeat {
                        Text("Ao voltar: \(wattsLabel(comparisonRepeat.watts)) · \(comparisonLabel(before: reference, after: comparisonRepeat)) em relação ao início")
                            .font(.callout).monospacedDigit()
                    } else {
                        Text("Opcional: desfaça a mudança, repita a mesma tarefa e guarde outra leitura após 30 s.")
                            .font(.caption).foregroundStyle(.secondary)
                        if comparisonRepeatStarted == nil {
                            Button("Começar a medir de novo") { comparisonRepeatStarted = Date() }
                                .buttonStyle(.bordered).disabled(current == nil)
                        } else {
                            Button("Guardar leitura de volta") { comparisonRepeat = repeatReading }
                                .buttonStyle(.bordered).disabled(repeatReading == nil)
                        }
                    }
                    Text("Compare com a mesma tarefa e condições. Variações não provam a causa.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Depois de fazer a mudança, espere pelo menos 30 s por novas leituras.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(start != nil
                     ? "A referência expirou ou a medição foi interrompida. Guarde outra para comparar."
                     : current == nil ? "Disponível após cerca de 30 s de leituras contínuas na bateria." : "Pronto para guardar a referência.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button {
                comparisonStart = current
                comparisonEnd = nil
                comparisonRepeat = nil
                comparisonRepeatStarted = nil
            } label: {
                Label(reference == nil ? "Guardar referência" : "Começar nova comparação", systemImage: "bookmark")
            }
            .buttonStyle(.bordered)
            .disabled(current == nil)
        }
    }

    private func comparisonLabel(before: PowerComparison.Window, after: PowerComparison.Window) -> String {
        switch PowerComparison.change(before: before, after: after) {
        case .lower(let delta): "\(wattsLabel(delta)) a menos"
        case .higher(let delta): "\(wattsLabel(delta)) a mais"
        case .similar: "Sem diferença clara"
        }
    }

    private func summary(_ reading: BatteryReading) -> some View {
        Card(padding: 19) {
            HStack(alignment: .center, spacing: 20) {
                if let charge = reading.charge {
                    RingGauge(value: charge, accent: accent, lineWidth: 8)
                        .frame(width: 88, height: 88)
                        .accessibilityLabel("Carga")
                        .accessibilityValue(Fmt.percent(charge))
                } else {
                    Image(systemName: "battery.0percent").font(.title).foregroundStyle(.secondary)
                        .frame(width: 88, height: 88).accessibilityLabel("Carga indisponível")
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(reading.status).font(.headline)
                    Text(help(for: reading)).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let trend = system.batteryHistory.recentDischarge() {
                        let drop = trend.points.formatted(.number.precision(.fractionLength(0...1)))
                        Text("Queda medida: \(drop) p.p. em \(trend.minutes) min fora da tomada.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if let watts = reading.dischargeWatts {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(wattsLabel(watts)).font(.title2.weight(.semibold)).monospacedDigit()
                        Text("Descarga indicada").font(.caption).foregroundStyle(.secondary)
                    }
                    .fixedSize()
                }
            }
        }
    }

    private func help(for reading: BatteryReading) -> String {
        if reading.source == .external {
            return "A potência da tomada não é medida aqui. Não mostramos zero como se fosse ausência de consumo."
        }
        if reading.dischargeWatts != nil {
            return "Potência de descarga pela tensão e corrente da bateria. Não é consumo por app."
        }
        if reading.source == .battery {
            return "Potência indisponível nesta leitura. A tendência de carga continua abaixo."
        }
        return "O macOS não confirmou a fonte de alimentação."
    }

    private func chart(title: String, symbol: String, name: String, samples: [Sample], bound: Double?,
                       format: @escaping (Double) -> String) -> some View {
        Card(title: title, symbol: symbol, accent: accent) {
            if let oldest = samples.first, let newest = samples.last, samples.count > 1 {
                Text("\(oldest.date.formatted(.dateTime.hour().minute())) – \(newest.date.formatted(.dateTime.hour().minute())) · leituras locais desde que o HealthCheck abriu, até 15 min")
                    .font(.caption).foregroundStyle(.secondary)
                LiveChart(series: [.init(name: name, samples: samples, accent: accent)], maxValue: bound, format: format)
                    .frame(height: 150)
            } else {
                Label(samples.isEmpty && bound == nil ? "Ainda sem leitura de potência na bateria" : "Coletando histórico…",
                      systemImage: "waveform")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            }
        }
    }

    private func formatMinutes(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let remainder = minutes % 60
        return remainder == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(remainder) min"
    }

    private func wattsLabel(_ watts: Double) -> String {
        "\(watts.formatted(.number.precision(.fractionLength(0...1)))) W"
    }
}
