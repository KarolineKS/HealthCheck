import SwiftUI

struct OverviewView: View {
    @Binding var selection: Pane
    @Environment(SystemMonitor.self) private var system
    @Environment(ProcessStore.self) private var processes
    @Environment(DockerStore.self) private var docker

    @State private var trend: Trend = .resources
    @State private var showDetails = false
    private enum Trend: String, CaseIterable, Identifiable {
        case resources = "CPU e memória"
        case network = "Rede"
        var id: Self { self }
    }

    private var machine: MachineInfo { system.machine }
    private var notices: [AttentionItem] {
        var items: [AttentionItem] = []
        let diskLevel = AttentionRules.diskLevel(capacity: system.disk.total, free: system.disk.free)
        if diskLevel != .normal {
            items.append(.init(id: "01-disk", severity: diskLevel == .critical ? .critical : .warning,
                               title: diskLevel == .critical ? "Disco quase sem espaço" : "Espaço livre baixo",
                               evidence: "\(Fmt.disk(system.disk.free)) livres agora. Confira o que ocupa espaço antes de remover.",
                               icon: "internaldrive", button: "Abrir Raio-X", pane: .spaceCheck))
        }
        if system.attention.sustainedMemoryPressure {
            let critical = system.memory.pressure == .critical
            let recovering = system.memory.pressure == .normal
            items.append(.init(id: "02-memory", severity: critical ? .critical : (recovering ? .info : .warning),
                               title: critical ? "Pressão de memória crítica" : (recovering ? "Memória voltando ao normal" : "Pressão de memória persistente"),
                               evidence: system.memory.swapUsed > 0
                                   ? "\(Fmt.memory(system.memory.swapUsed)) de swap em uso. Confira os apps antes de encerrar algum."
                                   : "Acompanhe a pressão e confira os apps que mais usam memória.",
                               icon: "memorychip", button: "Ver memória", pane: .memory))
        }
        if system.thermal == .serious || system.thermal == .critical {
            items.append(.init(id: "03-thermal", severity: system.thermal == .critical ? .critical : .warning,
                               title: "Pressão térmica \(system.thermal.label.lowercased())",
                               evidence: "O macOS detectou pressão térmica. Confira o uso de CPU e deixe o Mac ventilar.",
                               icon: "thermometer.medium", button: "Ver temperatura", pane: .temperature))
        }
        if case .notResponding = docker.status {
            items.append(.init(id: "04-docker", severity: .warning,
                               title: "Docker não respondeu na última leitura",
                               evidence: "O espaço recuperável ainda não foi medido. Não dá pra concluir que o Docker causou lentidão ou falta de espaço.",
                               icon: "shippingbox", button: "Ver Docker", pane: .docker))
        }
        return items
    }

    private var insightCard: some View {
        let priority = notices.filter { $0.pane != .docker }.sorted {
            $0.severity == $1.severity ? $0.id < $1.id : $0.severity.rawValue > $1.severity.rawValue
        }.first
        let cpu = InsightRules.sustainedCPU(system.cpuHistory)
        return Card(title: "O que investigar agora", symbol: "viewfinder", accent: .overview) {
            if let priority {
                Text(priority.title).font(.headline)
                Text("**Evidência:** \(priority.evidence)").font(.callout)
                Text("**Limite da leitura:** \(insightLimit(priority.pane))")
                    .font(.callout).foregroundStyle(.secondary)
                Button(priority.button) { selection = priority.pane }.buttonStyle(.bordered)
            } else if let cpu {
                Text("CPU ocupada por mais que um pico").font(.headline)
                Text("**Evidência:** pelo menos \(Int(cpu.floor.rounded(.down)))% de CPU por \(cpu.seconds) s.")
                    .font(.callout)
                Text("**Limite da leitura:** a medida é do Mac inteiro, não aponta um processo responsável.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Comparar processos") { selection = .processes }.buttonStyle(.bordered)
            } else if let battery = system.battery, battery.source == .battery,
                      let charge = battery.charge, charge <= 20 {
                Text("A carga está baixa").font(.headline)
                Text("**Evidência:** \(Fmt.percent(charge)) de carga fora da tomada.").font(.callout)
                Text("**Limite da leitura:** carga baixa não significa bateria ruim nem identifica consumo por app.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Investigar consumo") { selection = .battery }.buttonStyle(.bordered)
            } else if let docker = notices.first(where: { $0.pane == .docker }) {
                Text(docker.title).font(.headline)
                Text("**Evidência:** a leitura do motor falhou.").font(.callout)
                Text("**Limite da leitura:** \(insightLimit(.docker))")
                    .font(.callout).foregroundStyle(.secondary)
                Button(docker.button) { selection = .docker }.buttonStyle(.bordered)
            } else {
                Text("Ainda não há evidência suficiente pra priorizar uma investigação nas leituras recentes.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Investigar espaço em disco") { selection = .spaceCheck }.buttonStyle(.link)
            }
        }
    }

    private func insightLimit(_ pane: Pane) -> String {
        switch pane {
        case .spaceCheck: "O total não diz qual categoria cresceu nem o que é seguro remover."
        case .memory: "RAM ocupada ou swap não identificam um processo responsável."
        case .temperature: "É o estado térmico informado pelo macOS, não uma medição de temperatura."
        case .docker: "Sem resposta do motor, não dá pra medir espaço recuperável nem atribuir a lentidão ao Docker."
        default: "O sinal mostra uma mudança, não a causa."
        }
    }

    var body: some View {
        Page("Visão geral", subtitle: "Como teu Mac está agora e nas últimas horas.",
             symbol: "viewfinder", accent: .overview) {
            Button { selection = .tri } label: {
                Label("Perguntar ao Doc", systemImage: "triangle")
            }.buttonStyle(.bordered)
        } content: {
            summaryHero
            VitalsRow()
            WhatChangedCard(selection: $selection)
            LongHistoryCard()

            DisclosureGroup(isExpanded: $showDetails) {
                VStack(alignment: .leading, spacing: 14) {
                    AttentionPanel(entries: notices) { selection = $0 }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 130), spacing: 10), count: 3), spacing: 10) {
                        metric("CPU", Fmt.percent(system.cpu.total), "\(machine.totalCores) núcleos", .cpu)
                        metric("Memória", system.memory.pressure.label, "Pressão informada pelo macOS", .memory)
                        metric("GPU", system.gpu.available ? Fmt.percent(system.gpu.utilization) : "—",
                               system.gpu.available ? machine.gpuName : "Sensor indisponível", .gpu)
                    }
                    trendCard
                }.padding(.top, 12)
            } label: {
                Label("Mais leituras", systemImage: "chart.bar.xaxis")
                    .font(.callout.weight(.semibold))
            }
            .padding(15)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var summaryHero: some View { StatusBanner(selection: $selection) }

    private func metric(_ label: String, _ value: String, _ detail: String, _ pane: Pane) -> some View {
        Button { selection = pane } label: {
            Card(padding: 13) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(label, systemImage: pane == .cleanup ? "internaldrive" : pane.symbol)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    Text(value)
                        .font(.system(size: 23, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(OverviewPressStyle())
        .accessibilityLabel("\(label), \(value), \(detail)")
        .accessibilityHint("Abre \(pane.title)")
    }

    private func shortcut(_ title: String, _ detail: String, _ pane: Pane) -> some View {
        Button { selection = pane } label: {
            Card(padding: 12) {
                HStack(spacing: 9) {
                    Image(systemName: pane.symbol).font(.title3).foregroundStyle(pane.accent.start)
                        .frame(width: 23)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.callout.weight(.semibold)).lineLimit(2)
                        Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 45)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(OverviewPressStyle())
    }

    private var trendCard: some View {
        Card(padding: 16) {
            HStack {
                Label("Histórico ao vivo", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                Picker("Métrica do histórico", selection: $trend) {
                    ForEach(Trend.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
            }
            Group {
                switch trend {
                case .resources:
                    ChartLegend(items: [("CPU", .cpu, Fmt.percent(system.cpu.total)),
                                        ("Memória", .memory, Fmt.percent(system.memory.usedPercent))])
                    LiveChart(series: [.init(name: "CPU", samples: system.cpuHistory, accent: .cpu),
                                       .init(name: "Memória", samples: system.memoryHistory, accent: .memory)])
                        .frame(height: 176)
                case .network:
                    ChartLegend(items: [("Recebendo", .network, Fmt.rate(system.network.download)),
                                        ("Enviando", .ports, Fmt.rate(system.network.upload))])
                    LiveChart(series: [.init(name: "Recebendo", samples: system.downloadHistory, accent: .network),
                                       .init(name: "Enviando", samples: system.uploadHistory, accent: .ports)],
                              maxValue: nil, format: { Fmt.rate($0) })
                        .frame(height: 176)
                }
            }
        }
    }

    private var processesCard: some View {
        Card(title: "Apps e processos", symbol: "list.bullet.rectangle", accent: .processes) {
            let top = processes.topMemory(limit: 3)
            if top.isEmpty {
                Text("Aguardando a primeira leitura…").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(top) { process in
                ProcessRow(process: process, value: Fmt.memory(process.memory))
            }
            Button("Ver todos os processos") { selection = .processes }.buttonStyle(.link)
        }
    }
}

private struct OverviewSection: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.headline.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct PulseTrace: Shape {
    var samples: [Double]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard samples.count > 1 else { return path }
        for (index, sample) in samples.enumerated() {
            let x = rect.minX + rect.width * CGFloat(index) / CGFloat(samples.count - 1)
            let y = rect.maxY - rect.height * (0.12 + 0.76 * PlotLayout.scaledValue(sample, upperBound: 100) / 100)
            if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }
}

private struct OverviewPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.65 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
