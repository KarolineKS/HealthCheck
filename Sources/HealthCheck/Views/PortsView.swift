import SwiftUI

struct PortsView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case listening = "Portas abertas", connections = "Conexões ativas"
        var id: String { rawValue }
    }

    @Environment(PortStore.self) private var store
    @Environment(ProcessStore.self) private var processes
    @Environment(DockerStore.self) private var docker
    @State private var mode: Mode = .connections
    @State private var search = ""
    @State private var notice: String?
    @State private var expandedConnections: Set<Int32> = []
    private struct TerminationRequest {
        var entry: PortEntry?
        var connection: Connection?
        let process: ProcInfo
    }
    @State private var confirmKill: TerminationRequest?

    private var filtered: [PortEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return store.listening }
        if let port = Int(query), (1...65535).contains(port) {
            return store.listening.filter { $0.port == port }
        }
        return store.listening.filter {
            $0.program.lowercased().contains(query)
                || ($0.projectName?.lowercased().contains(query) ?? false)
                || $0.listenerAddresses.contains { $0.lowercased().contains(query) }
                || (container(for: $0)?.name.lowercased().contains(query) ?? false)
        }
    }

    var body: some View {
        Page("Rede", subtitle: "Veja quais apps se conectam e quais serviços aceitam conexões.",
             symbol: "network", accent: .ports) {
            HStack(spacing: 8) {
                if store.isLoading { ProgressView().controlSize(.small) }
                Button {
                    Task { await store.refresh() }
                } label: { Label("Atualizar", systemImage: "arrow.clockwise") }
                if store.includesSystem {
                    Button("Só os meus") { store.stopIncludingSystem() }
                } else {
                    Button {
                        store.refreshIncludingSystem()
                    } label: { Label("Incluir sistema", systemImage: "lock.open") }
                    .help("Mostra também portas de serviços do macOS e de outros usuários. Pede a senha de administrador.")
                }
            }
        } content: {
            HStack {
                Picker("", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
                Spacer()
                TextField(mode == .listening ? "Buscar porta, app ou projeto" : "Buscar app, PID ou endereço", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
            }

            if let error = store.lastError {
                Banner(text: error, symbol: "exclamationmark.triangle.fill", color: .orange) { store.lastError = nil }
            }

            if let notice {
                Banner(text: notice, symbol: "arrow.clockwise", color: .blue) { self.notice = nil }
            }
            switch mode {
            case .listening: listening
            case .connections: connections
            }
        }
        .task { if case .running = docker.status {} else { await docker.refresh() } }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirmKill != nil }, set: { if !$0 { confirmKill = nil } })) {
            Button("Pedir para encerrar", role: .destructive) { submitTermination() }
        } message: {
            if confirmKill?.connection != nil {
                Text("Isso pede para encerrar o app ou processo inteiro, não só este endereço. Outras conexões e tarefas dele também podem parar. Salve o que estiver fazendo antes.")
            } else {
                Text("O processo inteiro será afetado, inclusive outras portas. A porta só fica livre se ele realmente fechar.")
            }
        }
    }

    private var confirmTitle: String {
        guard let request = confirmKill else { return "" }
        if let entry = request.entry { return "Pedir para liberar a porta \(entry.port)?" }
        return "Pedir para \(request.process.name) encerrar?"
    }

    private func eligibleProcess(_ pid: Int32) -> ProcInfo? {
        guard let process = processes.process(pid: pid), process.isMine, !process.isSystem,
              process.started != nil, pid > 1, pid != ProcessInfo.processInfo.processIdentifier
        else { return nil }
        return process
    }

    private func submitTermination() {
        guard let request = confirmKill else { return }
        defer { confirmKill = nil }
        if let entry = request.entry {
            guard let path = entry.executablePath, PortStore.executable(of: entry.pid) == path,
                  store.listening.contains(where: { $0.id == entry.id && $0.executablePath == path })
            else {
                store.lastError = "A porta mudou ou não dá pra identificar o processo. Atualize a leitura."
                return
            }
        } else if let connection = request.connection {
            guard !store.includesSystem, let updated = store.lastUpdate,
                  Date().timeIntervalSince(updated) <= 16,
                  store.connections.contains(where: { $0.id == connection.id }) else {
                store.lastError = "A conexão não aparece numa leitura recente. Atualize para conferir."
                return
            }
        }
        guard processes.terminate(identified: request.process, force: false) else { return }
        notice = "Pedido de encerramento enviado a \(request.process.name). A lista vai mostrar o que continua aberto."
        Task {
            try? await Task.sleep(for: .seconds(1))
            await store.refresh()
        }
    }

    private func container(for entry: PortEntry) -> DockerContainer? {
        guard entry.proto == "TCP", entry.isDockerListener, case .running = docker.status else { return nil }
        let matches = docker.containers.filter { $0.isRunning && $0.publishedPorts(tcpOnly: true).contains(entry.port) }
        return matches.count == 1 ? matches.first : nil
    }

    // MARK: Listening

    @ViewBuilder private var listening: some View {
        let exposed = store.listening.filter { $0.exposure == .network }
        HStack(spacing: 12) {
            StatTile(title: "Portas por protocolo", value: "\(Set(store.listening.map { "\($0.proto)-\($0.port)" }).count)", symbol: "door.left.hand.open", accent: .ports)
            StatTile(title: "Fora do localhost", value: "\(exposed.count)",
                     detail: "Vínculos encontrados; acesso não testado",
                     symbol: "wifi", accent: .gpu, tint: exposed.isEmpty ? nil : .orange)
            StatTile(title: "Processos com porta", value: "\(Set(store.listening.map(\.pid)).count)",
                     symbol: "app.connected.to.app.below.fill", accent: .ports)
        }

        if filtered.isEmpty {
            Card {
                EmptyState(symbol: "network.slash", title: store.lastUpdate == nil ? "Leitura ainda indisponível" : (search.isEmpty ? "Nenhuma porta encontrada" : "Sem correspondência"),
                           message: store.lastUpdate == nil ? "Atualize a leitura para verificar." :
                               "Nenhum vínculo correspondente foi encontrado no escopo atual. Isso não garante que a porta esteja livre.")
            }
        } else {
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(filtered) { entry in
                        PortRow(entry: entry, container: container(for: entry)) {
                            if let process = eligibleProcess(entry.pid) {
                                confirmKill = .init(entry: entry, process: process)
                            } else {
                                store.lastError = "Não foi possível identificar esse processo com segurança."
                            }
                        }
                        if entry.id != filtered.last?.id { Divider().padding(.leading, 96) }
                    }
                }
            }
        }

        Text("TCP mostra serviços escutando. UDP mostra sockets locais com porta vinculada, sem conexão associada. Fora do localhost descreve o endereço, não confirma que firewall ou rede permitam acesso.")
            .font(.caption).foregroundStyle(.secondary)
    }

    // MARK: Connections

    private struct ConnectionGroup: Identifiable {
        let id: Int32
        let items: [Connection]
    }

    private var filteredConnections: [Connection] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return store.connections }
        return store.connections.filter { item in
            if item.command.lowercased().contains(query) { return true }
            if item.remote.contains(query) || String(item.pid) == query { return true }
            return processes.process(pid: item.pid)?.name.lowercased().contains(query) ?? false
        }
    }

    private func groupedConnections(_ list: [Connection]) -> [ConnectionGroup] {
        var byPID: [Int32: [Connection]] = [:]
        for item in list { byPID[item.pid, default: []].append(item) }
        var result = byPID.map { pair in ConnectionGroup(id: pair.key, items: pair.value) }
        result.sort { lhs, rhs in
            if lhs.items.count == rhs.items.count { return lhs.id < rhs.id }
            return lhs.items.count > rhs.items.count
        }
        return result
    }

    private var connections: some View {
        let list: [Connection] = filteredConnections
        let groups: [ConnectionGroup] = groupedConnections(list)
        return VStack(alignment: .leading, spacing: 14) {
            connectionSummary(count: list.count)
            if groups.isEmpty {
                connectionEmptyState
            }
            ForEach(groups) { group in connectionGroup(group) }
        }
    }

    private var connectionEmptyState: some View {
        Card {
            EmptyState(symbol: "point.3.connected.trianglepath.dotted",
                       title: store.lastUpdate == nil ? "Ainda sem leitura" : "Nenhuma conexão encontrada",
                       message: "Só aparecem conexões TCP estabelecidas que o Mac permitiu ler.")
        }
    }

    private func connectionSummary(count: Int) -> some View {
        Card(title: "Quem está usando a rede", symbol: "network", accent: .ports) {
            Text("Veja o destino de cada conexão TCP. Pra interromper uma só, feche a aba ou tarefa no app de origem. Aqui tu pode pedir para um app teu encerrar inteiro.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let update = store.lastUpdate {
                Label("Leitura \(Fmt.relative(update)) · \(count) conexões nesta lista", systemImage: "clock")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if store.includesSystem {
                Text("Nesta leitura administrativa, os controles de encerramento de conexão ficam desativados.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func connectionGroup(_ group: ConnectionGroup) -> some View {
        if let example = group.items.first {
            let name = processes.process(pid: group.id)?.name ?? example.command
            let expanded = Binding<Bool>(get: { expandedConnections.contains(group.id) }, set: { value in
                if value { expandedConnections.insert(group.id) }
                else { expandedConnections.remove(group.id) }
            })
            Card {
                DisclosureGroup(isExpanded: expanded) {
                    connectionGroupBody(group, example: example, name: name)
                } label: {
                    HStack(spacing: 9) {
                        Image(nsImage: IconCache.icon(forCommand: example.command, pid: group.id)).resizable().frame(width: 23, height: 23)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.headline).lineLimit(1)
                            Text("PID \(group.id)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        let count = group.items.count
                        Text("\(count) \(count == 1 ? "conexão" : "conexões")").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func connectionGroupBody(_ group: ConnectionGroup, example: Connection, name: String) -> some View {
        let ordered = group.items.sorted { ($0.remote, $0.local) < ($1.remote, $1.local) }
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(ordered) { connectionAddress($0) }
            if !store.includesSystem, let process = eligibleProcess(group.id) {
                Button("Pedir para encerrar \(name)…") {
                    confirmKill = .init(connection: example, process: process)
                }.buttonStyle(.bordered)
            } else {
                Label("Somente leitura para este processo", systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.top, 10)
    }

    private func connectionAddress(_ connection: Connection) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "arrow.left.arrow.right").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(connection.remote).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                Text("Endereço do Mac: \(connection.local)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }
    }

}

private struct PortRow: View {
    let entry: PortEntry
    let container: DockerContainer?
    let onKill: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 2) {
                Text("\(entry.port)").font(.system(size: 17, weight: .bold, design: .monospaced))
                Text(entry.proto).font(.caption2.weight(.medium))
            }
            .foregroundStyle(.white)
            .frame(width: 68, height: 46)
            .background(Accent.ports.gradient, in: RoundedRectangle(cornerRadius: 9))

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(nsImage: IconCache.icon(forCommand: entry.command, pid: entry.pid))
                        .resizable().frame(width: 18, height: 18).accessibilityHidden(true)
                    Text(entry.program).font(.headline).lineLimit(1)
                    Text("PID \(entry.pid)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(entry.listenerAddresses.joined(separator: " · "))
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("Detalhes") {
                    VStack(alignment: .leading, spacing: 4) {
                        if let path = entry.executablePath { Text("Executável: \(Fmt.shortPath(path))") }
                        else { Text("Caminho do executável não disponível nesta leitura.") }
                        if let path = entry.workingDirectory { Text("Pasta de trabalho: \(Fmt.shortPath(path))") }
                        if let container { Text("Publicada por Docker: \(container.name) · \(container.image)") }
                        else if entry.isDockerListener { Text("Processo do Docker. Container específico não confirmado.") }
                        if let hint = entry.service { Text("Uso comum do número, não detectado: \(hint.name)") }
                    }
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .padding(.top, 4)
                }
                .font(.caption)
                if let container {
                    Label("Docker · \(container.name)", systemImage: "shippingbox")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 3) {
                Pill(text: entry.exposure.label, color: entry.exposure == .local ? .green : .orange,
                     symbol: entry.exposure == .local ? "lock.fill" : "wifi")
                HStack(spacing: 2) {
                    if let url = entry.url {
                        iconButton("safari", "Tentar abrir \(url.absoluteString)") { NSWorkspace.shared.open(url) }
                    }
                    if let folder = entry.workingDirectory ?? container?.workingDirectory {
                        iconButton("folder", "Abrir a pasta de trabalho") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: folder))
                        }
                    }
                    iconButton("doc.on.doc", "Copiar os endereços medidos") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(entry.listenerAddresses.joined(separator: "\n"), forType: .string)
                    }
                    iconButton("xmark.circle", "Solicitar encerramento do processo", color: .red, action: onKill)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
    }

    private func iconButton(_ symbol: String, _ help: String, color: Color = .secondary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
    }
}
