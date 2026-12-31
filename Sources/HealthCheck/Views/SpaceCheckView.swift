import SwiftUI

struct SpaceCheckpoint: Codable, Equatable {
    let date: Date
    let capacity: Int64
    let free: Int64

    init?(date: Date = Date(), capacity: Int64, free: Int64) {
        guard capacity > 0, (0...capacity).contains(free) else { return nil }
        self.date = date
        self.capacity = capacity
        self.free = free
    }

    func difference(capacity currentCapacity: Int64, free currentFree: Int64) -> Int64? {
        guard capacity == currentCapacity, (0...capacity).contains(currentFree) else { return nil }
        return currentFree - free
    }
}

struct SpaceCheckView: View {
    @Binding var selection: Pane
    @Environment(SystemMonitor.self) private var system
    @Environment(DockerStore.self) private var docker
    @AppStorage("spaceCheckpointV1") private var storedCheckpoint: Data = Data()
    @State private var dockerAllocated: Int64?
    @State private var hasReadDockerDisk = false
    @State private var targetGB = ""
    @State private var bootUsage: BootDiskUsage?
    @State private var bootLoaded = false

    private var disk: DiskSnapshot { system.disk }
    private var checkpoint: SpaceCheckpoint? { try? JSONDecoder().decode(SpaceCheckpoint.self, from: storedCheckpoint) }
    private var diskReadable: Bool { disk.total > 0 && (0...disk.total).contains(disk.free) }
    private var tight: Bool { AttentionRules.diskLevel(capacity: disk.total, free: disk.free) != .normal }
    private var dockerBytes: Int64? { docker.diskImageSize ?? dockerAllocated }

    var body: some View {
        Page("Raio-X de espaço", subtitle: "Entenda o que ocupa o disco antes de decidir o que tirar.",
             symbol: "viewfinder", accent: .overview) {
            Label("Só leitura", systemImage: "lock.shield")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        } content: {
            leadCard
            WhatChangedCard(selection: $selection)
            taskGoalCard
            BootDiskMapView(usage: bootUsage, loaded: bootLoaded)
            HiddenSpaceCard(selection: $selection)
            StorageMapView()
            evidence
            checkpointCard
        }
        .task { await refresh() }
        .task {
            bootUsage = await Task.detached { BootDiskUsage.read() }.value
            bootLoaded = true
        }
    }

    private var taskGoalCard: some View {
        let normalized = targetGB.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        let target = Double(normalized).flatMap { value in
            value.isFinite && (0.1...1_000_000).contains(value) ? Int64(value * 1_000_000_000) : nil
        }
        return Card(title: "Espaço pra continuar", symbol: "arrow.forward.circle", accent: .overview) {
            Text("Se uma atualização ou exportação pediu um total de espaço livre, informe esse número. O HealthCheck compara com o espaço medido agora.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Ex.: 25", text: $targetGB).textFieldStyle(.roundedBorder).frame(maxWidth: 110)
                    .accessibilityLabel("Espaço total necessário em gigabytes")
                Text("GB livres necessários").foregroundStyle(.secondary)
                Spacer()
                Button("Medir agora") { system.refreshDisk() }.buttonStyle(.bordered)
            }
            if let target, diskReadable {
                let gap = target - disk.free
                if gap > 0 {
                    Text("Faltam \(Fmt.disk(gap)) para esse alvo.").font(.headline)
                    Text("Comece pelo Mapa de pastas abaixo. Revise no Finder antes de mover qualquer arquivo.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("O espaço medido já atinge o alvo.").font(.headline)
                    Text("Tente a tarefa de novo. O HealthCheck não confirma se a atualização ou exportação vai concluir.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else if !normalized.isEmpty && target == nil {
                Text("Digite um número de GB válido, como 12 ou 12,5.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var leadCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(tight ? "ESPAÇO APERTADO" : "ARMAZENAMENTO", systemImage: tight ? "exclamationmark.circle" : "internaldrive")
                .font(.caption2.weight(.semibold))
                .tracking(1.1)
                .foregroundStyle(tight ? Color(red: 1, green: 0.76, blue: 0.49) : Color(red: 0.55, green: 0.87, blue: 0.84))

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(diskReadable ? Fmt.disk(disk.free) : "Sem leitura")
                    .font(.system(size: 40, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                if diskReadable { Text("livres agora").font(.headline).foregroundStyle(.white.opacity(0.78)) }
            }
            .accessibilityElement(children: .combine)

            if diskReadable {
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { geo in
                        Capsule().fill(.white.opacity(0.18))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color(red: 0.31, green: 0.78, blue: 0.81))
                                    .frame(width: geo.size.width * disk.usedPercent / 100)
                            }
                    }
                    .frame(height: 7)
                    .accessibilityHidden(true)
                    HStack {
                        Text("\(Fmt.disk(disk.used)) em uso")
                        Spacer()
                        Text("\(Fmt.disk(disk.total)) no volume")
                    }
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.white.opacity(0.82))
                }
            }

            Text(diskReadable
                 ? "Esse é o espaço livre medido agora. O Finder pode mostrar mais porque o macOS consegue recuperar espaço quando precisa."
                 : "Não foi possível medir este volume. Atualize a leitura antes de decidir o que remover.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button { selection = .cleanup } label: {
                    Label("Revisar arquivos", systemImage: "folder")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: 0x376E72))
                Button {
                    Task { await refresh() }
                } label: {
                    Label("Atualizar leitura", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .environment(\.colorScheme, .dark)
                Spacer(minLength: 0)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 19).fill(
                LinearGradient(colors: [Color(hex: 0x111F33), Color(hex: 0x214C53)],
                               startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    private var evidence: some View {
        Card(title: "O que foi medido", symbol: "checkmark.seal", accent: .disk) {
            reading(symbol: "internaldrive", title: "Disponível segundo o macOS",
                    value: diskReadable ? Fmt.disk(disk.available) : "—",
                    explanation: "Inclui espaço que o sistema pode liberar. Não some esse valor ao espaço livre.")
            Divider().opacity(0.55)
            reading(symbol: "shippingbox", title: "Disco virtual do Docker Desktop",
                    value: dockerBytes.map { Fmt.disk($0) } ?? (hasReadDockerDisk ? "Não medido" : "Lendo…"),
                    explanation: dockerBytes == nil
                        ? "Pode estar em outro local ou não estar acessível. Isso não quer dizer que ocupa zero."
                        : "É a parte do disco virtual já alocada no Mac. Não é uma estimativa de quanto dá pra limpar.")
            Divider().opacity(0.55)
            reading(symbol: "questionmark.circle", title: "Espaço recuperável no Docker",
                    value: reclaimable.map { Fmt.disk($0) } ?? "Não confirmado",
                    explanation: reclaimExplanation)
            Button("Abrir diagnóstico do Docker") { selection = .docker }
                .buttonStyle(.link)
        }
    }

    private var reclaimable: Int64? {
        guard case .running = docker.status, !docker.summary.isEmpty else { return nil }
        return docker.totalReclaimable
    }

    private var reclaimExplanation: String {
        if reclaimable != nil {
            return "Estimativa do motor do Docker. Esse total não é necessariamente o espaço que volta pro Mac."
        }
        if case .notResponding = docker.status {
            return "O motor não respondeu. Não dá pra saber quanto seria possível recuperar nem recomendar apagar volumes."
        }
        return "Ainda não há uma leitura do motor. Volumes podem guardar bancos de dados; não trate como cache."
    }

    private var checkpointCard: some View {
        Card(title: "Comparar antes e depois", symbol: "clock.arrow.circlepath", accent: .overview) {
            Text("Guarde uma leitura, revise os arquivos e volte aqui. O HealthCheck registra só o total e o espaço livre, sem listar nomes de arquivos.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let checkpoint {
                Label("Leitura guardada: \(Fmt.disk(checkpoint.free)) livres · \(Fmt.relative(checkpoint.date))",
                      systemImage: "bookmark")
                    .font(.callout)
                if let delta = checkpoint.difference(capacity: disk.total, free: disk.free), diskReadable {
                    Text(delta == 0 ? "Sem mudança desde a leitura guardada." :
                        "\(Fmt.disk(abs(delta))) \(delta > 0 ? "a mais" : "a menos") de espaço livre desde a leitura.")
                        .font(.callout.weight(.semibold))
                    Text("Outros apps também podem alterar esse número.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("A leitura atual não é comparável com a anterior.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Button {
                if let value = SpaceCheckpoint(capacity: disk.total, free: disk.free),
                   let data = try? JSONEncoder().encode(value) { storedCheckpoint = data }
            } label: {
                Label(checkpoint == nil ? "Guardar leitura inicial" : "Atualizar ponto de comparação", systemImage: "bookmark")
            }
            .buttonStyle(.bordered)
            .disabled(!diskReadable)
        }
    }

    private func reading(symbol: String, title: String, value: String, explanation: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.callout.weight(.medium)).frame(width: 22)
                .foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout.weight(.semibold))
                Text(explanation).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            Text(value).font(.callout.weight(.medium)).monospacedDigit().lineLimit(1)
        }
    }

    private func refresh() async {
        system.refreshDisk()
        dockerAllocated = await Task.detached(priority: .utility) { DockerStore.dockerDiskImageSize() }.value
        hasReadDockerDisk = true
    }
}
