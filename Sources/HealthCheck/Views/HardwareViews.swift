import SwiftUI

// MARK: - CPU

struct CPUView: View {
    @Environment(SystemMonitor.self) private var system
    @Environment(ProcessStore.self) private var processes
    @Environment(HealthCheckNavigation.self) private var navigation

    var body: some View {
        let cpu = system.cpu
        let machine = system.machine
        Page("CPU", subtitle: "\(machine.chip) · \(machine.performanceCores) núcleos de desempenho + \(machine.efficiencyCores) de eficiência",
             symbol: "cpu", accent: .cpu) {
            Button { navigation.requestedPane = .temperature } label: {
                Label("Ver temperatura", systemImage: "thermometer.medium")
            }.buttonStyle(.bordered)
        } content: {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                StatTile(title: "Uso total", value: Fmt.percent(cpu.total), symbol: "speedometer", accent: .cpu,
                         tint: Color.load(cpu.total))
                StatTile(title: "Apps (usuário)", value: Fmt.percent(cpu.user), symbol: "person", accent: .cpu)
                StatTile(title: "Sistema", value: Fmt.percent(cpu.system), symbol: "gearshape.2", accent: .cpu)
                StatTile(title: "Carga média", value: Fmt.number(cpu.load1, decimals: 2),
                         detail: "5 min \(Fmt.number(cpu.load5, decimals: 2)) · 15 min \(Fmt.number(cpu.load15, decimals: 2))",
                         symbol: "chart.bar", accent: .cpu)
            }

            ThermalStatusView(state: system.thermal, measurement: system.cpuTemperature)

            Card(title: "Histórico", symbol: "waveform.path.ecg", accent: .cpu) {
                LiveChart(series: [.init(name: "CPU", samples: system.cpuHistory, accent: .cpu)])
                    .frame(height: 200)
            }

            Card(title: "Núcleos", symbol: "square.grid.3x3", accent: .cpu) {
                Text("A carga ideal fica espalhada. Um núcleo em 100% e os outros parados indica um processo travado numa única tarefa.")
                    .font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 10)], spacing: 10) {
                    ForEach(Array(cpu.cores.enumerated()), id: \.offset) { index, load in
                        CoreBar(index: index, load: load,
                                isEfficiency: index < machine.efficiencyCores && machine.performanceCores > 0)
                    }
                }
            }

            Card(title: "Processos que mais usam CPU", symbol: "flame", accent: .cpu) {
                if let error = processes.lastError { Banner(text: error) { processes.lastError = nil } }
                Text("100% equivale a um núcleo inteiro; um app pode passar disso usando vários.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(processes.top(by: \.cpu, limit: 10)) { process in
                    ProcessRow(process: process, value: Fmt.percent(process.cpu, decimals: 1),
                               valueColor: Color.load(process.cpu)) {
                        processes.terminate(identified: process, force: false)
                    }
                    Divider().opacity(0.4)
                }
            }
        }
    }
}

private struct CoreBar: View {
    let index: Int
    let load: Double
    let isEfficiency: Bool

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07))
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LinearGradient(colors: [Color.load(load), Accent.cpu.start], startPoint: .top, endPoint: .bottom))
                        .frame(height: PlotLayout.meterWidth(load / 100, available: geometry.size.height))
                        .animation(.smooth, value: load)
                }
            }
            .frame(height: 80)
            Text(Fmt.percent(load)).font(.caption2.weight(.semibold)).monospacedDigit()
            Text("\(isEfficiency ? "E" : "P")\(index + 1)").font(.caption2).foregroundStyle(.tertiary)
        }
        .help(isEfficiency ? "Núcleo de eficiência" : "Núcleo de desempenho")
    }
}

// MARK: - GPU

struct GPUView: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        let gpu = system.gpu
        let machine = system.machine
        Page("GPU", subtitle: "\(machine.gpuName)\(machine.gpuCores > 0 ? " · \(machine.gpuCores) núcleos" : "")",
             symbol: "cube.transparent", accent: .gpu) {
            if !gpu.available {
                Card {
                    EmptyState(symbol: "questionmark.square.dashed", title: "Sem leitura da GPU",
                               message: "Este Mac não expõe estatísticas da GPU para apps comuns.")
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    Card {
                        VStack(spacing: 10) {
                            RingGauge(value: gpu.utilization, accent: .gpu, lineWidth: 16, label: "em uso")
                                .frame(width: 170, height: 170)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .frame(width: 230)
                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            StatTile(title: "Renderização", value: Fmt.percent(gpu.renderer),
                                     detail: "Desenho de pixels, efeitos, vídeo", symbol: "paintbrush", accent: .gpu)
                            StatTile(title: "Geometria (tiler)", value: Fmt.percent(gpu.tiler),
                                     detail: "Preparação de cenas 3D", symbol: "square.grid.3x3.topleft.filled", accent: .gpu)
                        }
                        HStack(spacing: 12) {
                            StatTile(title: "Memória da GPU", value: Fmt.memory(gpu.memoryUsed),
                                     detail: "Compartilhada com a RAM (memória unificada)", symbol: "memorychip", accent: .memory)
                            StatTile(title: "Núcleos", value: machine.gpuCores > 0 ? "\(machine.gpuCores)" : "—",
                                     detail: machine.gpuName, symbol: "cpu", accent: .gpu)
                        }
                    }
                }

                Card(title: "Histórico", symbol: "waveform.path.ecg", accent: .gpu) {
                    LiveChart(series: [.init(name: "GPU", samples: system.gpuHistory, accent: .gpu)])
                        .frame(height: 220)
                }

                Card(title: "Como ler", symbol: "lightbulb", accent: .gpu) {
                    Text("No Mac com chip Apple, CPU e GPU dividem a mesma memória. Uso alto de GPU parado no tempo costuma vir de navegador com muitas abas com vídeo, de jogos, de editores de vídeo ou de modelos de IA rodando localmente (Ollama, LM Studio). O macOS não informa o uso de GPU por app sem privilégios de administrador.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Memory

struct MemoryView: View {
    @Environment(SystemMonitor.self) private var system
    @Environment(ProcessStore.self) private var processes
    @State private var purgeResult: String?
    @State private var isPurging = false

    var body: some View {
        let memory = system.memory
        Page("Memória", subtitle: "\(Fmt.memory(memory.total)) de memória unificada", symbol: "memorychip", accent: .memory) {
            Card(title: "Como a memória está dividida", symbol: "chart.bar.doc.horizontal", accent: .memory) {
                SegmentBar(segments: [
                    .init(label: "Apps", value: Double(memory.app), color: Color(hex: 0x8B5CF6), detail: Fmt.memory(memory.app)),
                    .init(label: "Fixa (sistema)", value: Double(memory.wired), color: Color(hex: 0xEC4899), detail: Fmt.memory(memory.wired)),
                    .init(label: "Comprimida", value: Double(memory.compressed), color: Color(hex: 0xF59E0B), detail: Fmt.memory(memory.compressed)),
                    .init(label: "Cache de arquivos", value: Double(memory.cached), color: Color(hex: 0x38BDF8), detail: Fmt.memory(memory.cached)),
                    .init(label: "Livre", value: Double(memory.free), color: Color.primary.opacity(0.15), detail: Fmt.memory(memory.free)),
                ], height: 22)
            }
            MemoryExplainer(memory: memory, processes: processes.processes)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                StatTile(title: "Em uso", value: Fmt.memory(memory.used), detail: Fmt.percent(memory.usedPercent) + " do total",
                         symbol: "memorychip", accent: .memory)
                StatTile(title: "Pressão", value: memory.pressure.label,
                         detail: memory.pressure == .normal ? "Tudo certo" : "Feche apps pesados",
                         symbol: "gauge.with.needle", accent: .memory,
                         tint: memory.pressure == .normal ? .green : (memory.pressure == .warning ? .orange : .red))
                StatTile(title: "Swap", value: Fmt.memory(memory.swapUsed),
                         detail: memory.swapTotal > 0 ? "de \(Fmt.memory(memory.swapTotal)) no disco" : "Sem uso de disco",
                         symbol: "arrow.left.arrow.right", accent: .memory,
                         tint: memory.swapUsed > 2_000_000_000 ? .orange : nil)
                StatTile(title: "Cache (devolvível)", value: Fmt.memory(memory.cached),
                         detail: "O macOS libera quando um app pede", symbol: "tray.full", accent: .network)
            }

            LongHistoryCard(metric: .memory)
            DisclosureGroup("Opções avançadas de memória") {
                Card(title: "Liberar cache", symbol: "wind", accent: .memory) {
                    Text("RAM em uso não é, por si só, um problema. O macOS já libera o cache quando um app precisa. Acompanhe a pressão de memória e o swap antes de intervir.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        purge()
                    } label: {
                        Label(isPurging ? "Liberando…" : "Liberar cache da memória", systemImage: "sparkles")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isPurging)
                    Text("Essa ação pede a senha de administrador.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let purgeResult {
                        Text(purgeResult).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 8)
            }
            .font(.callout)

            Card(title: "Quem está usando mais memória", symbol: "person.3", accent: .memory) {
                if let error = processes.lastError { Banner(text: error) { processes.lastError = nil } }
                Text("“Encerrar” pede para o app fechar normalmente — ele pode perguntar se você quer salvar.")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(processes.topMemory(limit: 12)) { process in
                    ProcessRow(process: process, value: Fmt.memory(process.memory)) {
                        processes.terminate(identified: process, force: false)
                    }
                    Divider().opacity(0.4)
                }
            }
        }
    }

    private func purge() {
        isPurging = true
        let before = system.memory.cached
        let result = Admin.run("/usr/sbin/purge")
        isPurging = false
        switch result {
        case .success:
            Task {
                try? await Task.sleep(for: .seconds(2))
                let after = system.memory.cached
                purgeResult = before > after ? "\(Fmt.memory(before - after)) de cache liberados." : "Cache liberado."
            }
        case .failure(let error):
            if !error.cancelled { purgeResult = error.message }
        }
    }
}

/// Plain-language reading of the memory numbers: a verdict, what each part means, and who is heavy (helpers grouped).
struct MemoryExplainer: View {
    let memory: MemorySnapshot
    let processes: [ProcInfo]

    struct Group: Identifiable { let name: String; let bytes: Int64; let count: Int; var id: String { name } }

    /// The app a process belongs to: the outermost ".app" in its path (so Arc's "Browser Helper" counts as Arc).
    nonisolated static func appName(_ process: ProcInfo) -> String {
        if process.name.contains(" do app ") { return appName(process.name) }
        if let range = process.path.range(of: ".app/") ?? (process.path.hasSuffix(".app") ? process.path.range(of: ".app", options: .backwards) : nil),
           let start = process.path[..<range.lowerBound].lastIndex(of: "/") {
            let name = String(process.path[process.path.index(after: start)..<range.lowerBound])
            if !name.isEmpty { return name == "Docker" || name.hasPrefix("com.docker") ? "Docker" : name }
        }
        return appName(process.name)
    }

    nonisolated static func appName(_ process: String) -> String {
        if let range = process.range(of: " do app ") { return String(process[range.upperBound...]) }
        if process.lowercased().hasPrefix("com.docker") || process.hasPrefix("Docker") { return "Docker" }
        for marker in [" Helper", " (", " Web Content", " Networking", " Graphics"] {
            if let range = process.range(of: marker) { return String(process[..<range.lowerBound]) }
        }
        return process
    }

    private var groups: [Group] {
        Dictionary(grouping: processes.filter { $0.memory > 0 }, by: { Self.appName($0) })
            .map { Group(name: $0.key, bytes: $0.value.reduce(0) { $0 + $1.memory }, count: $0.value.count) }
            .sorted { $0.bytes > $1.bytes }
            .prefix(6).map { $0 }
    }

    private var verdict: (String, String, Color) {
        let heavy = ProcessStore.heaviestApp(processes).map { "\($0.name) (\(Fmt.memory($0.bytes)))" } ?? "um app pesado"
        switch memory.pressure {
        case .critical:
            return ("A RAM não está dando conta", "O Mac está trocando dados com o disco o tempo todo, e isso deixa tudo lento. Fecha \(heavy) ou outros apps grandes agora.", .red)
        case .warning:
            return ("A memória está apertada", "Já tem \(Fmt.memory(memory.swapUsed)) indo para o disco. Quem mais pesa: \(heavy). Fechar ele alivia na hora.", .orange)
        case .normal where AttentionRules.swapIsHeavy(used: memory.swapUsed, total: memory.total):
            return ("Falta RAM para tudo o que está aberto", "O macOS não deu alerta agora, mas \(Fmt.memory(memory.swapUsed)) estão no disco porque não cabem na RAM. Trocar de app pode ficar lento. Quem mais pesa: \(heavy). Fechar ele alivia.", .orange)
        case .normal where memory.swapUsed > 2_000_000_000:
            return ("Funcionando, mas já faltou RAM antes", "Agora está tranquilo, mas o Mac precisou usar \(Fmt.memory(memory.swapUsed)) do disco como memória em algum momento (o swap diminui aos poucos; reiniciar zera). Quem mais pesa: \(heavy).", .orange)
        default:
            return ("A memória está folgada", "RAM “cheia” no Mac é normal: o macOS usa o que sobra como cache para abrir tudo mais rápido, e devolve na hora quando precisa.", Color(hex: 0x2FBF8F))
        }
    }

    var body: some View {
        let (title, detail, color) = verdict
        Card(title: "O que isso quer dizer", symbol: "text.bubble", accent: .memory) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title3.weight(.semibold))
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                row(Color(hex: 0x8B5CF6), "Apps", memory.app, "O que os teus apps estão usando. É a parte que tu controlas fechando apps e abas.")
                row(Color(hex: 0xEC4899), "Fixa", memory.wired, "Reservada pelo macOS e pela GPU. Não pode sair da RAM.")
                row(Color(hex: 0xF59E0B), "Comprimida", memory.compressed, "Dados de apps parados que o macOS espremeu para caber mais. Muita compressão = RAM apertada.")
                row(Color(hex: 0x38BDF8), "Cache de arquivos", memory.cached, "Arquivos abertos há pouco, guardados para abrir rápido. Na prática conta como livre.")
                row(Color.gray, "Swap (no disco)", memory.swapUsed, "Quando a RAM não basta, o macOS usa o SSD como memória. É bem mais lento. O macOS devolve aos poucos.")
            }

            if !groups.isEmpty {
                Divider()
                Text("Quem mais pesa (somando as partes de cada app)").font(.callout.weight(.semibold))
                let top = max(1, Double(groups.map(\.bytes).max() ?? 0))
                ForEach(groups) { group in
                    HStack(spacing: 10) {
                        Text(group.name).font(.callout).frame(width: 190, alignment: .leading).lineLimit(1)
                        GeometryReader { geo in
                            Capsule().fill(Accent.memory.gradient)
                                .frame(width: PlotLayout.meterWidth(Double(group.bytes) / top, available: geo.size.width, minimum: 4))
                        }
                        .frame(height: 8)
                        Text(Fmt.memory(group.bytes)).font(.callout.weight(.semibold)).monospacedDigit().frame(width: 80, alignment: .trailing)
                        Text(group.count > 1 ? "\(group.count) partes" : "").font(.caption).foregroundStyle(.tertiary).frame(width: 60, alignment: .leading)
                    }
                }
            }
        }
    }

    private func row(_ color: Color, _ name: String, _ bytes: UInt64, _ text: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(name).font(.callout.weight(.medium))
            Text(Fmt.memory(bytes)).font(.callout).monospacedDigit().gridColumnAlignment(.trailing)
            Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
