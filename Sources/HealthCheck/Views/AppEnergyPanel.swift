import SwiftUI

struct AppEnergyPanel: View {
    let accent: Accent

    private enum Sort: String, CaseIterable, Identifiable {
        case energy = "Energia da CPU", cpu = "CPU recente", memory = "Memória", name = "Nome"
        var id: Self { self }
    }

    private struct Candidate: Sendable {
        let pid: Int32
        let launchedAt: Date?
    }

    private struct EnergySample {
        let started: Date?
        let result: AppPowerReading
    }

    private struct Row: Identifiable {
        let process: ProcInfo
        let reading: AppPowerReading
        var id: Int32 { process.pid }
    }

    @Environment(ProcessStore.self) private var processes
    @State private var previous: [Int32: AppEnergyCounter] = [:]
    @State private var sampled: [Int32: EnergySample] = [:]
    @State private var sampledAt: TimeInterval?
    @State private var query = ""
    @State private var sort: Sort = .energy
    @State private var showAll = false

    private var apps: [ProcInfo] { processes.processes.filter { $0.isApp && $0.isMine && !$0.isSystem } }

    private func rows(now: TimeInterval) -> [Row] {
        apps.map { process in
            if !AppEnergyReader.supportedArchitecture || process.started == nil {
                return Row(process: process, reading: .unavailable)
            }
            if let item = sampled[process.pid], item.started == process.started {
                let stale = sampledAt.map { now - $0 > 12 } ?? true
                return Row(process: process, reading: stale ? .waiting : item.result)
            }
            return Row(process: process, reading: .waiting)
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 3)) { _ in
            content(rows(now: ProcessInfo.processInfo.systemUptime))
        }
        .task {
            guard AppEnergyReader.supportedArchitecture else { return }
            while !Task.isCancelled {
                await sample()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func content(_ all: [Row]) -> some View {
        let measured = all.filter { $0.reading.watts != nil }.count
        let waiting = all.filter { $0.reading == .waiting }.count
        let unavailable = all.count - measured - waiting
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = all.filter { search.isEmpty || $0.process.name.localizedCaseInsensitiveContains(search) ||
            String($0.process.pid) == search }.sorted(by: ordered)
        let display = showAll || !search.isEmpty ? visible : Array(visible.prefix(6))

        return Card(title: "Energia de CPU por app", symbol: "bolt", accent: accent) {
            if measured > 0, let leader = all.filter({ $0.reading.watts != nil }).sorted(by: { ($0.reading.watts ?? 0) > ($1.reading.watts ?? 0) }).first,
               let value = leader.reading.watts {
                Label("\(leader.process.name) teve a maior estimativa medida: \(powerLabel(value)).", systemImage: "waveform.path")
                    .font(.callout.weight(.semibold))
            } else if let active = all.filter({ $0.process.sustainedCPU }).max(by: { ($0.process.recentCPU ?? 0) < ($1.process.recentCPU ?? 0) }),
                      let average = active.process.recentCPU {
                Label("\(active.process.name) manteve CPU alta: média de \(Fmt.percent(average)) de um núcleo. Isso indica atividade, não energia.", systemImage: "cpu")
                    .font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(!AppEnergyReader.supportedArchitecture ? "Este Mac não disponibiliza esta estimativa de energia." :
                      "Ainda não há uma leitura de energia comparável.")
                    .font(.callout.weight(.medium))
            }

            HStack(alignment: .top, spacing: 8) {
                coverage("Medidos", value: measured, color: .green)
                coverage("Aguardando", value: waiting, color: .secondary)
                coverage("Sem estimativa", value: unavailable, color: .secondary)
            }
            .padding(.vertical, 4)

            HStack {
                TextField("Buscar app ou PID", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Buscar app ou PID")
                Picker("Ordenar", selection: $sort) {
                    ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().fixedSize()
                .accessibilityLabel("Ordenar por")
            }

            if visible.isEmpty {
                Text(search.isEmpty ? "Nenhum app do teu usuário foi identificado nesta leitura." : "Nenhum app corresponde à busca.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 0) {
                    columns("App e PID", "Energia", "CPU recente", "Memória")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    ForEach(display) { row in
                        Divider().opacity(0.4)
                        columns(row.process.name + " · " + String(row.process.pid),
                                energyLabel(row.reading),
                                row.process.recentCPU.map { Fmt.percent($0, decimals: 1) } ?? "—",
                                row.process.memory >= 0 ? Fmt.memory(row.process.memory) : "—")
                            .font(.caption)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(accessibilityDescription(row))
                    }
                }
            }
            if search.isEmpty && visible.count > 6 {
                Button(showAll ? "Mostrar menos" : "Ver todos os \(visible.count) apps") {
                    showAll.toggle()
                }
                .buttonStyle(.bordered)
            }

            DisclosureGroup("Como ler estes valores") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("A estimativa usa a energia da CPU do processo principal em um intervalo de cerca de 5 s. Não mede tela, GPU ou processos auxiliares. Não é uma divisão da descarga da bateria.")
                    Text("Sem estimativa não significa 0 W. CPU recente é a média de atividade; 100% equivale a um núcleo. Memória é do processo principal. ‘—’ indica leitura indisponível.")
                    Text("A busca cobre todos os apps que o macOS identificou para teu usuário nesta leitura.")
                }
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
            }
            .font(.caption.weight(.medium))
        }
    }

    private func coverage(_ name: String, value: Int, color: Color) -> some View {
        HStack(spacing: 5) {
            Text(String(value)).font(.headline.monospacedDigit()).foregroundStyle(color)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func columns(_ app: String, _ energy: String, _ cpu: String, _ memory: String) -> some View {
        HStack(spacing: 7) {
            Text(app).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading).help(app)
            Text(energy).frame(width: 88, alignment: .trailing).monospacedDigit()
            Text(cpu).frame(width: 70, alignment: .trailing).monospacedDigit()
            Text(memory).frame(width: 66, alignment: .trailing).monospacedDigit()
        }
        .padding(.vertical, 6)
    }

    private func accessibilityDescription(_ row: Row) -> String {
        let cpu = row.process.recentCPU.map { Fmt.percent($0, decimals: 1) } ?? "indisponível"
        let memory = row.process.memory >= 0 ? Fmt.memory(row.process.memory) : "indisponível"
        return "\(row.process.name), PID \(row.process.pid), energia \(energyLabel(row.reading)), CPU recente \(cpu), memória \(memory)"
    }

    private func ordered(_ a: Row, _ b: Row) -> Bool {
        switch sort {
        case .energy:
            if a.reading.watts != b.reading.watts { return (a.reading.watts ?? -1) > (b.reading.watts ?? -1) }
        case .cpu:
            if a.process.recentCPU != b.process.recentCPU { return (a.process.recentCPU ?? -1) > (b.process.recentCPU ?? -1) }
        case .memory:
            if a.process.memory != b.process.memory { return a.process.memory > b.process.memory }
        case .name: break
        }
        let order = a.process.name.localizedStandardCompare(b.process.name)
        return order == .orderedSame ? a.id < b.id : order == .orderedAscending
    }

    private func energyLabel(_ reading: AppPowerReading) -> String {
        switch reading {
        case .waiting: "Aguardando"
        case .unavailable: "Sem estimativa"
        case .measured(let value): powerLabel(value)
        }
    }

    private func powerLabel(_ watts: Double) -> String {
        if watts < 0.001 { return "< 1 mW" }
        if watts < 1 { return "\((watts * 1000).formatted(.number.precision(.fractionLength(0)))) mW" }
        return "\(watts.formatted(.number.precision(.fractionLength(0...1)))) W"
    }

    @MainActor private func sample() async {
        let candidates = apps.map { Candidate(pid: $0.pid, launchedAt: $0.started) }
        let captured = await Task.detached(priority: .utility) {
            candidates.compactMap { app in
                app.launchedAt.flatMap { AppEnergyReader.capture(pid: app.pid, launchedAt: $0) }
            }
        }.value
        guard !Task.isCancelled else { return }
        let current = Dictionary(captured.map { ($0.pid, $0) }, uniquingKeysWith: { _, last in last })
        sampled = Dictionary(candidates.map { app in
            (app.pid, EnergySample(started: app.launchedAt,
                result: AppPowerReading(current: current[app.pid], previous: previous[app.pid])))
        }, uniquingKeysWith: { _, last in last })
        sampledAt = ProcessInfo.processInfo.systemUptime
        previous = current
    }
}
