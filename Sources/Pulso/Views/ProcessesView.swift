import SwiftUI

struct ProcessesView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "Todos", apps = "Apps", mine = "Meus", system = "Sistema"
        var id: String { rawValue }
    }

    @Environment(ProcessStore.self) private var store
    @Environment(PortStore.self) private var ports
    @State private var search = ""
    @State private var filter: Filter = .all
    @State private var selection = Set<Int32>()
    @State private var sortOrder = [KeyPathComparator(\ProcInfo.cpu, order: .reverse)]
    @State private var confirmForce: ProcInfo?
    @State private var showTable = false

    private var rows: [ProcInfo] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.processes
            .filter { process in
                switch filter {
                case .all: true
                case .apps: process.isApp
                case .mine: process.isMine
                case .system: process.isSystem
                }
            }
            .filter { query.isEmpty || $0.name.lowercased().contains(query) || "\($0.pid)" == query || $0.path.lowercased().contains(query) }
            .sorted(using: sortOrder)
    }

    private var selected: ProcInfo? {
        selection.count == 1 ? store.process(pid: selection.first!) : nil
    }

    var body: some View {
        let portsByPID = ports.portsByPID
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                IconBadge(symbol: "list.bullet.rectangle", accent: .processes, size: 30)
                Text("Processos").font(.title2.bold())
                Spacer()
                Button(showTable ? "Visão guiada" : "Tabela completa") {
                    showTable.toggle()
                }
                .buttonStyle(.bordered)
                TextField("Buscar nome, PID ou caminho", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 130, idealWidth: 200, maxWidth: 220)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            if showTable {
                HStack {
                    Picker("Filtro", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 280)
                    Spacer()
                    Text("\(rows.count) de \(store.processes.count)").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
                technicalTable(portsByPID: portsByPID)
                if let process = selected { detailBar(process) }
            } else {
                guided(portsByPID: portsByPID)
            }
        }
        .confirmationDialog("Forçar o encerramento de \(confirmForce?.name ?? "")?", isPresented: Binding(
            get: { confirmForce != nil }, set: { if !$0 { confirmForce = nil } })) {
            Button("Forçar encerramento", role: .destructive) {
                if let process = confirmForce { store.terminate(identified: process, force: true) }
                confirmForce = nil
            }
        } message: {
            Text("O processo para na hora, sem chance de salvar nada. Use só se “Encerrar” não funcionou.")
        }
    }

    private func technicalTable(portsByPID: [Int32: [Int]]) -> some View {
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Nome", value: \.name) { process in
                    HStack(spacing: 8) {
                        Image(nsImage: IconCache.icon(for: process)).resizable().frame(width: 18, height: 18)
                        Text(process.name).lineLimit(1)
                    }
                }
                .width(min: 180, ideal: 260)
                TableColumn("CPU agora", value: \.cpu) { process in
                    Text(process.hasIntervalCPU ? Fmt.percent(process.cpu, decimals: 1) : "—")
                        .monospacedDigit()
                        .foregroundStyle(process.sustainedCPU ? .orange : .primary)
                }
                .width(min: 60, ideal: 70)
                TableColumn("CPU média") { process in
                    Text(process.recentCPU.map { Fmt.percent($0, decimals: 1) } ?? "—")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 64, ideal: 78)
                TableColumn("Memória", value: \.memory) { process in
                    Text(process.memory >= 0 ? Fmt.memory(process.memory) : "—").monospacedDigit()
                }
                .width(min: 80, ideal: 95)
                TableColumn("Portas") { process in
                    if let matches = portsByPID[process.pid] {
                        let list = Array(Set(matches)).sorted()
                        Text(list.prefix(3).map { ":\($0)" }.joined(separator: " ") + (list.count > 3 ? " +\(list.count - 3)" : ""))
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(Accent.ports.start)
                    }
                }
                .width(min: 60, ideal: 90)
                TableColumn("Threads", value: \.threads) { process in
                    Text(process.threads > 0 ? "\(process.threads)" : "—").monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 50, ideal: 60)
                TableColumn("PID", value: \.pid) { process in
                    Text("\(process.pid)").monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 50, ideal: 60)
                TableColumn("Usuário", value: \.user) { process in
                    Text(process.user).foregroundStyle(.secondary)
                }
                .width(min: 60, ideal: 90)
            }
            .contextMenu(forSelectionType: Int32.self) { pids in
                if let pid = pids.first, let process = store.process(pid: pid) {
                    actions(for: process)
                }
            }

    }

    private func guided(portsByPID: [Int32: [Int]]) -> some View {
        let source = store.processes
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches = source.filter { $0.name.lowercased().contains(query) || "\($0.pid)" == query || $0.path.lowercased().contains(query) }
        let sustained = source.filter(\.sustainedCPU).sorted {
            ($0.recentCPU ?? 0, $0.pid) > ($1.recentCPU ?? 0, $1.pid)
        }
        let apps = source.filter(\.isApp).sorted { ($0.memory, $0.pid) > ($1.memory, $1.pid) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !query.isEmpty {
                    groupCard("Resultados da busca", icon: "magnifyingglass", processes: Array(matches.prefix(20)),
                              empty: "Nenhum processo corresponde a esta busca.", known: portsByPID)
                    if matches.count > 20 {
                        Button("Ver todos os \(matches.count) resultados") { filter = .all; showTable = true }
                    }
                } else {
                    groupCard("CPU alta por pelo menos 10 s", icon: "waveform.path", processes: Array(sustained.prefix(5)),
                              empty: source.isEmpty ? "Aguardando a primeira leitura." :
                                  "Nenhum processo foi destacado. O HealthCheck não trata picos isolados como atividade sustentada.",
                              known: portsByPID)
                    groupCard("Apps com mais memória em uso", icon: "memorychip", processes: Array(apps.prefix(5)),
                              empty: "Nenhum app com janela foi identificado nesta leitura.", known: portsByPID)
                    Text("Memória em uso não significa problema. CPU é medida por núcleo: 100% equivale a um núcleo em uso.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
            .frame(maxWidth: 950)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let process = selected { detailBar(process) }
        }
    }

    private func groupCard(_ title: String, icon: String, processes: [ProcInfo], empty: String,
                           known: [Int32: [Int]]) -> some View {
        Card(title: title, symbol: icon, accent: .processes) {
            if processes.isEmpty {
                Text(empty).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(processes) { process in
                if process.pid != processes.first?.pid { Divider().opacity(0.45) }
                Button {
                    selection = selection == [process.pid] ? [] : [process.pid]
                } label: {
                    HStack(spacing: 10) {
                        Image(nsImage: IconCache.icon(for: process)).resizable().frame(width: 27, height: 27)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(process.name).font(.callout.weight(.semibold)).lineLimit(1)
                            let ports = Array(Set(known[process.pid] ?? [])).sorted()
                            Text("PID \(process.pid)" + (ports.isEmpty ? "" : " · porta \(ports[0])" +
                                (ports.count > 1 ? " +\(ports.count - 1)" : "")))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if process.sustainedCPU, let average = process.recentCPU {
                            Text("\(Fmt.percent(average, decimals: 1)) CPU").font(.caption.weight(.medium)).monospacedDigit()
                        }
                        if process.memory >= 0 {
                            Text(Fmt.memory(process.memory)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Image(systemName: selection.contains(process.pid) ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(selection.contains(process.pid) ? Color.accentColor.opacity(0.10) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func actions(for process: ProcInfo) -> some View {
        Button("Encerrar") { store.terminate(identified: process, force: false) }.disabled(!canQuit(process))
        Button("Forçar encerramento…") { confirmForce = process }.disabled(!canQuit(process))
        Divider()
        if !process.path.isEmpty {
            Button("Mostrar no Finder") {
                NSWorkspace.shared.selectFile(process.path, inFileViewerRootedAtPath: "")
            }
        }
        Button("Copiar PID") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("\(process.pid)", forType: .string)
        }
    }

    private func canQuit(_ process: ProcInfo) -> Bool {
        process.isMine && !process.isSystem && process.pid != ProcessInfo.processInfo.processIdentifier && process.started != nil
    }

    private func detailBar(_ process: ProcInfo) -> some View {
        HStack(spacing: 14) {
            Image(nsImage: IconCache.icon(for: process)).resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(process.name) · PID \(process.pid)").font(.headline)
                Text(process.path.isEmpty ? "Caminho indisponível" : Fmt.shortPath(process.path))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                Text("Processo pai: \(store.process(pid: process.ppid)?.name ?? "\(process.ppid)")" +
                     (process.started.map { " · Aberto \(Fmt.relative($0))" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Menu("Ações") { actions(for: process) }
                .fixedSize()
            Button {
                selection.removeAll()
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Fechar detalhes")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }
}
