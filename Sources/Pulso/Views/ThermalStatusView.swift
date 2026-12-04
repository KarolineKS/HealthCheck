import SwiftUI

struct ThermalStatusView: View {
    let state: ProcessInfo.ThermalState
    let measurement: CPUTemperatureReading?
    var showsSensors = true

    private var color: Color {
        switch state {
        case .nominal: .secondary
        case .fair: .yellow
        case .serious: .orange
        case .critical: .red
        @unknown default: .secondary
        }
    }

    var body: some View {
        Card(title: "Pressão térmica do sistema", symbol: "thermometer.medium", accent: .gpu) {
            HStack(alignment: .center) {
                Text("Sinal informado pelo macOS")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Pill(text: state.label, color: color)
            }

            Text(state.thermalExplanation)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            if showsSensors { sensorDetails }
        }
    }

    @ViewBuilder private var sensorDetails: some View {
            Divider().opacity(0.5)
            if let measurement {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sensores internos da CPU").font(.callout.weight(.semibold))
                    if let value = measurement.performance {
                        sensorRow("Grupo de desempenho", hottest: value)
                    }
                    if let value = measurement.efficiency {
                        sensorRow("Grupo de eficiência", hottest: value)
                    }
                    Text("Sensor mais quente entre os lidos em cada grupo. Fonte: AppleSMC. Não mede a carcaça nem toda a CPU.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Label("Temperatura da CPU (°C) não disponível", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
    }

    private func sensorRow(_ group: String, hottest: CPUTemperatureReading.Group) -> some View {
        HStack {
            Text(group).font(.callout)
            Text("\(hottest.count) \(hottest.count == 1 ? "sensor" : "sensores")")
                .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text("\(hottest.maximum.formatted(.number.precision(.fractionLength(1)))) °C")
                .font(.callout.weight(.semibold)).monospacedDigit()
        }
    }
}


struct TemperatureView: View {
    @Environment(SystemMonitor.self) private var system
    @Environment(ProcessStore.self) private var processes
    @Binding var selection: Pane

    struct Part: Identifiable {
        let name: String
        let symbol: String
        let celsius: Double
        let comfortable: Double
        let hot: Double
        let note: String
        var id: String { name }
        var level: VitalTile.Level { celsius >= hot ? .critical : celsius >= comfortable ? .warning : .good }
    }

    private var parts: [Part] {
        guard let r = system.cpuTemperature else { return [] }
        var list: [Part] = []
        func add(_ name: String, _ symbol: String, _ group: CPUTemperatureReading.Group?, _ ok: Double, _ hot: Double, _ note: String) {
            if let group { list.append(Part(name: name, symbol: symbol, celsius: group.maximum, comfortable: ok, hot: hot, note: note)) }
        }
        // M1 and M2 report every core under the same sensor family, so there is no separate efficiency group.
        add(r.efficiency == nil ? "CPU" : "CPU · desempenho", "cpu", r.performance, 90, 105,
            r.efficiency == nil ? "Todos os núcleos do processador. Até ~100 °C sob carga é normal."
                                : "Núcleos que fazem o trabalho pesado. Até ~100 °C sob carga é normal.")
        add("CPU · eficiência", "leaf", r.efficiency, 90, 105, "Núcleos de tarefas leves e em segundo plano.")
        add("GPU", "cube.transparent", r.gpu, 90, 105, "Gráficos, vídeo, jogos e IA local (como o Doc).")
        add("SSD", "internaldrive", r.ssd, 55, 70, "Acima de 70 °C o SSD reduz a velocidade para se proteger.")
        add("Bateria", "battery.75percent", r.battery, 36, 40, "Bateria quente envelhece mais rápido. É a peça mais sensível ao calor.")
        add("Apoio das mãos", "hand.raised", r.palmRest, 36, 42, "O que tu sentes no teclado. Conforto, não risco.")
        add("Ar interno", "wind", r.airflow, 58, 68, "Ar que passa dentro do Mac. Sobe quando a ventilação está tapada.")
        return list
    }

    struct Heater { let name: String; let cpu: Double; let sustained: Bool }

    private var heaters: [Heater] {
        let busy: [ProcInfo] = processes.processes.filter { $0.cpu > 3 }
        let groups: [String: [ProcInfo]] = Dictionary(grouping: busy) { MemoryExplainer.appName($0) }
        var list: [Heater] = []
        for (name, members) in groups {
            let cpu: Double = members.reduce(0.0) { total, p in total + (p.recentCPU ?? p.cpu) }
            if cpu > 8 { list.append(Heater(name: name, cpu: cpu, sustained: members.contains { $0.sustainedCPU })) }
        }
        return Array(list.sorted { $0.cpu > $1.cpu }.prefix(5))
    }

    private var verdict: (title: String, detail: String, color: Color) {
        let r = system.cpuTemperature
        let chip = [r?.performance?.maximum, r?.efficiency?.maximum, r?.gpu?.maximum].compactMap { $0 }.max()
        let fans = r?.fans ?? []
        let fansIdle = fans.allSatisfy(\.isIdle)
        let fanText = fans.isEmpty ? "" : fans.allSatisfy { $0.rpm < 1 } ? "Ventoinhas paradas."
            : fansIdle ? "Ventoinhas no mínimo, sem esforço." : "Ventoinhas a \(Int((fans.map(\.effort).max() ?? 0) * 100))% da força."
        let top = heaters.first.map { "\($0.name) é o que mais aquece agora (\(Int($0.cpu))% de CPU)." } ?? ""
        if system.thermal == .serious || system.thermal == .critical {
            return ("Quente demais", "O macOS está reduzindo a velocidade para esfriar. \(top)", Color(hex: 0xE5534B))
        }
        if let battery = r?.battery?.maximum, battery >= 40 {
            return ("Bateria quente (\(Int(battery)) °C)", "Isso desgasta a bateria. Tira o Mac de cima de tecido e, se estiver carregando, pode esperar esfriar. \(top)", Color(hex: 0xE8A33D))
        }
        guard let chip else {
            return (system.thermal.label, "Este Mac não informa graus, só o nível térmico do macOS.", Color(hex: 0x2FBF8F))
        }
        if chip >= 95 {
            return ("Trabalhando pesado", "O chip está em \(Int(chip)) °C. É normal sob carga; preocupa só se ficar assim com o Mac parado. \(fanText) \(top)", Color(hex: 0xE8A33D))
        }
        if chip < 65 {
            return (fansIdle ? "Frio e silencioso" : "Frio", "O chip está em \(Int(chip)) °C. \(fanText) Nada esquentando o Mac agora.", Color(hex: 0x2FBF8F))
        }
        return ("Temperatura normal", "O chip está em \(Int(chip)) °C. \(fanText) \(top)", Color(hex: 0x2FBF8F))
    }

    var body: some View {
        let v = verdict
        Page("Temperatura", subtitle: "Cada peça do Mac, o que é normal para ela e o que está esquentando.",
             symbol: "thermometer.medium", accent: .gpu) {
            Button {
                TriInbox.shared.pending = "Meu Mac está quente? O que está esquentando e o que eu faço?"
                selection = .tri
            } label: { Label("Perguntar ao Doc", systemImage: "triangle") }.buttonStyle(.bordered)
        } content: {
            Card(padding: 18) {
                HStack(alignment: .center, spacing: 18) {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.08), lineWidth: 10)
                        Circle().trim(from: 0, to: min(1, max(0.02, ((system.cpuTemperature?.hottest ?? 30) - 20) / 90)))
                            .stroke(v.color, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
                        VStack(spacing: 0) {
                            Text(system.cpuTemperature?.hottest.map { "\(Int($0))°" } ?? "—")
                                .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                            Text("mais quente").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 104, height: 104)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(v.title).font(.title2.weight(.semibold))
                        Text(v.detail.trimmingCharacters(in: .whitespaces)).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Pill(text: "Nível térmico do macOS: \(system.thermal.label.lowercased())",
                             color: system.thermal == .nominal ? .green : system.thermal == .fair ? .orange : .red)
                    }
                    Spacer(minLength: 0)
                }
            }

            if !parts.isEmpty {
                Card(title: "Peça por peça", symbol: "square.grid.2x2", accent: .gpu) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(parts) { partTile($0) }
                    }
                }
            }

            if let fans = system.cpuTemperature?.fans, !fans.isEmpty {
                Card(title: "Ventoinhas", symbol: "fan", accent: .gpu) {
                    ForEach(Array(fans.enumerated()), id: \.offset) { index, fan in
                        HStack(spacing: 12) {
                            Image(systemName: "fan").foregroundStyle(.secondary)
                                .rotationEffect(.degrees(fan.rpm > 1 ? 360 : 0))
                                .animation(fan.rpm > 1 ? .linear(duration: max(0.25, 2 - fan.fraction * 1.8)).repeatForever(autoreverses: false) : .default, value: fan.rpm)
                            Text(fans.count > 1 ? "Ventoinha \(index + 1)" : "Ventoinha").frame(width: 90, alignment: .leading)
                            bar(fan.effort, color: fan.effort > 0.6 ? Color(hex: 0xE8A33D) : Color(hex: 0x38BDF8))
                            Text(fan.rpm < 1 ? "parada" : fan.isIdle ? "mínimo · \(Int(fan.rpm)) rpm" : "\(Int(fan.rpm)) rpm").font(.callout.weight(.semibold)).monospacedDigit()
                                .frame(width: 150, alignment: .trailing)
                        }
                    }
                    Text(fans.allSatisfy(\.isIdle)
                         ? "Paradas ou no mínimo é o normal num Mac com chip Apple: elas só aceleram quando o chip esquenta de verdade."
                         : "Girando para tirar calor. Deixe as saídas de ar (atrás, perto da tela) livres; evite usar na cama ou no colo com coberta.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            LongHistoryCard(metric: .temperature)

            Card(title: "O que está esquentando", symbol: "flame", accent: .gpu) {
                if heaters.isEmpty {
                    Text("Nenhum app usando CPU de forma relevante agora.").font(.callout).foregroundStyle(.secondary)
                } else {
                    let top = max(100, heaters.first?.cpu ?? 100)
                    ForEach(heaters, id: \.name) { item in
                        HStack(spacing: 10) {
                            Text(item.name).font(.callout).frame(width: 190, alignment: .leading).lineLimit(1)
                            bar(item.cpu / top, color: item.sustained ? Color(hex: 0xE5534B) : Color(hex: 0xE8A33D))
                            Text("\(Int(item.cpu))%").font(.callout.weight(.semibold)).monospacedDigit().frame(width: 56, alignment: .trailing)
                            Text(item.sustained ? "há minutos" : "agora").font(.caption).foregroundStyle(.tertiary).frame(width: 70, alignment: .leading)
                        }
                    }
                    Text("100% = um núcleo inteiro ocupado. O que está pesado “há minutos” é o que mais esquenta.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Ver processos") { selection = .processes }.buttonStyle(.link)
                }
            }

            ThermalStatusView(state: system.thermal, measurement: nil, showsSensors: false)
        }
    }

    private func partTile(_ part: Part) -> some View {
        let color: Color = part.level == .critical ? Color(hex: 0xE5534B) : part.level == .warning ? Color(hex: 0xE8A33D) : Color(hex: 0x2FBF8F)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: part.symbol).foregroundStyle(.secondary).frame(width: 18)
                Text(part.name).font(.callout.weight(.medium))
                Spacer()
                Text("\(Int(part.celsius.rounded())) °C").font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
                    .foregroundStyle(part.level == .good ? Color.primary : color)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    let markerWidth = min(2, geo.size.width)
                    Rectangle().fill(Color(hex: 0xE8A33D).opacity(0.5)).frame(width: markerWidth)
                        .offset(x: (geo.size.width - markerWidth) * scale(part.comfortable, part))
                    Capsule().fill(color)
                        .frame(width: PlotLayout.meterWidth(scale(part.celsius, part), available: geo.size.width, minimum: 4))
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                .clipShape(Capsule())
            }
            .frame(height: 6)
            Text("Confortável até \(Int(part.comfortable)) °C · \(part.note)").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func scale(_ value: Double, _ part: Part) -> Double {
        let low = 20.0, high = part.hot + 5
        return min(1, max(0, (value - low) / (high - low)))
    }

    private func bar(_ fraction: Double, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule().fill(color).frame(width: PlotLayout.meterWidth(fraction, available: geo.size.width, minimum: 4))
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            .clipShape(Capsule())
        }
        .frame(height: 8)
    }
}
