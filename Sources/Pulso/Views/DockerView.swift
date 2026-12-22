import SwiftUI

struct DockerView: View {
    @Environment(DockerStore.self) private var docker
    @State private var pendingCandidate: DockerCleanupCandidate?
    @State private var confirmCache = false
    @State private var expandedGroups: Set<DockerCleanup> = []
    @State private var pendingDown: DockerProject?
    @State private var pendingVolume: DockerVolume?
    @State private var pendingImage: DockerImage?
    @State private var confirmRestart = false
    @State private var showAllImages = false

    var body: some View {
        Page("Docker", subtitle: subtitle, symbol: "shippingbox", accent: .docker) {
            HStack(spacing: 8) {
                if docker.isLoading || docker.isLoadingSizes || docker.busyAction != nil {
                    ProgressView().controlSize(.small)
                    Text(docker.busyAction ?? (docker.isLoadingSizes ? "Medindo tamanhos…" : "Carregando…"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button { Task { await docker.refresh() } } label: { Label("Atualizar", systemImage: "arrow.clockwise") }
                    .disabled(docker.isLoading || docker.busyAction != nil)
            }
        } content: {
            if let message = docker.message {
                Card(padding: 12) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(message).font(.callout).textSelection(.enabled)
                        Spacer()
                        Button { docker.message = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Dispensar mensagem")
                    }
                }
            }
            if let warning = docker.inventoryWarning {
                Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary)
            }
            if let warning = docker.usageWarning {
                Label(warning, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary)
            }
            switch docker.status {
            case .unknown, .checking:
                Card { EmptyState(symbol: "shippingbox", title: "Procurando o Docker…", message: "") }
            case .notInstalled:
                Card {
                    EmptyState(symbol: "shippingbox", title: "Docker não encontrado",
                               message: "Instale o Docker Desktop, OrbStack ou Colima para ver seus projetos aqui.")
                }
            case .notResponding(let reason):
                notResponding(reason)
                cleanupCard
            case .running:
                DockerSafeCleanCard()
                running
            }
        }
        .task { await docker.refresh() }
        .confirmationDialog("Remover \(pendingCandidate?.name ?? "este item")?",
                            isPresented: Binding(get: { pendingCandidate != nil }, set: { if !$0 { pendingCandidate = nil } })) {
            Button("Remover este item", role: .destructive) {
                if let candidate = pendingCandidate { Task { await docker.removeReviewed(candidate) } }
                pendingCandidate = nil
            }
        } message: {
            Text(pendingCandidate?.kind.detail ?? "")
        }
        .confirmationDialog("Limpar o cache órfão de build?", isPresented: $confirmCache) {
            Button("Limpar cache órfão", role: .destructive) {
                Task { await docker.cleanDanglingBuildCache() }
            }
        } message: {
            Text("O Docker escolhe quais registros órfãos do builder atual podem ser descartados. Não remove imagens, containers ou volumes. Os próximos builds podem demorar mais.")
        }
        .confirmationDialog("Remover os containers de \(pendingDown?.name ?? "")?",
                            isPresented: Binding(get: { pendingDown != nil }, set: { if !$0 { pendingDown = nil } })) {
            Button("Remover containers") {
                if let project = pendingDown { Task { await docker.down(project: project) } }
                pendingDown = nil
            }
        } message: {
            Text("Roda `docker compose down`: para e apaga os containers e a rede do projeto. Volumes (seus dados) e imagens continuam; `docker compose up` traz tudo de volta.")
        }
        .confirmationDialog("Apagar o volume \(pendingVolume?.name.prefix(24) ?? "")?",
                            isPresented: Binding(get: { pendingVolume != nil }, set: { if !$0 { pendingVolume = nil } })) {
            Button("Apagar volume e os dados dele", role: .destructive) {
                if let volume = pendingVolume { Task { await docker.remove(volume: volume) } }
                pendingVolume = nil
            }
        } message: {
            Text("Volumes guardam dados de bancos e uploads. Isso não pode ser desfeito.")
        }
        .confirmationDialog("Remover a imagem \(pendingImage?.name ?? "")?",
                            isPresented: Binding(get: { pendingImage != nil }, set: { if !$0 { pendingImage = nil } })) {
            Button("Remover imagem", role: .destructive) {
                if let image = pendingImage { Task { await docker.remove(image: image) } }
                pendingImage = nil
            }
        } message: {
            Text("Ela poderá precisar ser baixada ou construída de novo.")
        }
        .confirmationDialog("Reiniciar o Docker Desktop?", isPresented: $confirmRestart) {
            Button("Reiniciar Docker Desktop", role: .destructive) {
                Task { await docker.restartDockerDesktop() }
            }
        } message: {
            Text("Os containers em execução podem parar durante a reinicialização.")
        }
    }

    private var subtitle: String {
        if case .running(let version) = docker.status { return "Docker \(version) · projetos, imagens e uso de disco" }
        return "Projetos, imagens e uso de disco"
    }

    // MARK: Not responding

    private func notResponding(_ reason: String) -> some View {
        Card(padding: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "shippingbox")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.orange)
                    .frame(width: 36, height: 36)
                    .background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    Text("O Docker não respondeu").font(.headline)
                    Text("O HealthCheck não conseguiu medir o que pode ser limpo. Você pode ver os critérios abaixo; as ações de limpeza ficam bloqueadas até o motor responder.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let size = docker.diskImageSize {
                        Text("Disco virtual alocado no Mac: **\(Fmt.disk(size))**. Isso não é espaço recuperável.")
                            .font(.callout)
                    }
                    HStack {
                        Button("Abrir Docker Desktop") { docker.openDockerDesktop() }
                            .buttonStyle(.borderedProminent)
                            .tint(Accent.docker.start)
                        Button("Reiniciar Docker Desktop…") { confirmRestart = true }
                            .buttonStyle(.bordered)
                    }
                    .disabled(docker.busyAction != nil)
                    DisclosureGroup("Detalhes técnicos") {
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(.top, 5)
                    }
                    .font(.caption)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Running

    @ViewBuilder private var running: some View {
        reviewInsight
        cleanupCard
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
            if let size = docker.diskImageSize {
                StatTile(title: "Disco virtual no Mac", value: Fmt.disk(size), detail: "Alocado no Mac, não recuperável estimado", symbol: "externaldrive", accent: .docker)
            }
            ForEach(docker.summary) { row in
                StatTile(title: row.label, value: Fmt.disk(row.size),
                         detail: row.reclaimable > 0 ? "\(Fmt.disk(row.reclaimable)) recuperáveis no Docker · \(row.total) itens" : "\(row.total) itens",
                         symbol: symbol(for: row.type), accent: .docker)
            }
        }

        projectsSection
        imagesCard
    }

    private func symbol(for type: String) -> String {
        switch type {
        case "Images": "square.stack.3d.up"
        case "Containers": "shippingbox"
        case "Local Volumes": "cylinder.split.1x2"
        default: "hammer"
        }
    }

    private var reviewInsight: some View {
        Card(title: "Por onde começar", symbol: "scope", accent: .docker) {
            if let item = docker.reviewFocus, let size = item.size {
                Text("\(item.kind.title): \(item.name)")
                    .font(.callout.weight(.semibold)).lineLimit(2).truncationMode(.middle)
                Text("Maior item medido entre cache de build sem uso e imagens órfãs: \(Fmt.disk(size)).")
                    .font(.callout).monospacedDigit()
                Text("Esse tamanho vem do Docker. Não prevê quanto espaço vai voltar ao Mac. Volumes com dados ficam fora desta sugestão.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button {
                    expandedGroups.insert(item.kind)
                } label: {
                    Label("Abrir categoria para revisar", systemImage: "list.bullet")
                }
                .buttonStyle(.bordered).controlSize(.small)
            } else if docker.isLoading || docker.busyAction != nil {
                Text("Aguardando a próxima leitura; nenhuma ação é recomendada com dados incompletos.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Nenhum alvo de revisão com tamanho conhecido foi confirmado no cache sem uso ou nas imagens órfãs. Confira as categorias abaixo; tamanho desconhecido não é zero.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var cleanupCard: some View {
        Card(title: "O que dá pra revisar", symbol: "checklist", accent: .docker, padding: 18) {
            Text("Abra uma categoria para ver os itens. Os tamanhos são do Docker, não uma promessa de espaço devolvido ao Mac.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(DockerCleanup.allCases) { kind in
                if kind != DockerCleanup.allCases.first { Divider().opacity(0.65) }
                reviewGroup(kind)
            }
        }
    }

    private func reviewGroup(_ kind: DockerCleanup) -> some View {
        let entries = docker.candidates(kind)
        let expanded = Binding(
            get: { expandedGroups.contains(kind) },
            set: { open in
                if open { expandedGroups.insert(kind) } else { expandedGroups.remove(kind) }
            }
        )
        return DisclosureGroup(isExpanded: expanded) {
            VStack(alignment: .leading, spacing: 10) {
                Text(kind.detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let entries, !entries.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(entries) { entry in
                            candidateRow(entry)
                            if entry.id != entries.last?.id { Divider().opacity(0.45) }
                        }
                    }
                    if kind == .buildCache {
                        Button("Limpar cache órfão…") { confirmCache = true }
                            .controlSize(.small)
                            .disabled(docker.isLoading || docker.busyAction != nil)
                        Text("A limpeza atua no cache órfão que o Docker identificar, não em todos os registros listados.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if kind == .unusedVolumes {
                        Label("Revisão apenas nesta lista. Nenhum volume entra em limpeza em lote.", systemImage: "lock")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else if entries != nil {
                    Text("Nenhum item identificado.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(docker.isLoading ? "Aguardando a leitura dos detalhes do Docker." : "O Docker não confirmou o uso desses itens. Atualize para tentar de novo.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: kind.symbol).frame(width: 17).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(kind.title).font(.callout.weight(.semibold))
                Spacer(minLength: 4)
                SafetyBadge(safety: kind.safety)
                Text(entries.map { "\($0.count) itens" } ?? (docker.isLoading ? "Lendo…" : "Não medido"))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private func candidateRow(_ entry: DockerCleanupCandidate) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    .help(entry.name)
                Text(entry.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            Text(entry.size.map { Fmt.disk($0) } ?? "Não medido")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .help(entry.kind == .danglingImages || entry.kind == .unusedImages ? "Tamanho exclusivo informado pelo Docker" : "Tamanho informado pelo Docker")
            if entry.kind != .buildCache && entry.kind != .unusedVolumes {
                Button("Remover…") { pendingCandidate = entry }
                    .controlSize(.small)
                    .disabled(docker.isLoading || docker.busyAction != nil)
            }
        }
        .padding(.vertical, 7)
    }

    @ViewBuilder private var projectsSection: some View {
        Text("Projetos").font(.title3.bold()).padding(.top, 6)
        if docker.projects.isEmpty {
            Card {
                if docker.isLoading && docker.lastUpdate == nil {
                    EmptyState(symbol: "shippingbox", title: "Carregando projetos…", message: "")
                } else if docker.inventoryWarning != nil {
                    EmptyState(symbol: "shippingbox", title: "Inventário incompleto", message: "Atualize para tentar carregar os dados novamente.")
                } else {
                    EmptyState(symbol: "shippingbox", title: "Nenhum projeto", message: "Nenhum container ou volume encontrado.")
                }
            }
        }
        ForEach(docker.projects) { project in
            ProjectCard(project: project, actionsDisabled: docker.isLoading || docker.busyAction != nil,
                        onStart: { Task { await docker.start(project: project) } },
                        onStop: { Task { await docker.stop(project: project) } },
                        onDown: { pendingDown = project },
                        onToggle: { container in Task { await docker.toggle(container: container) } },
                        onRemoveVolume: { pendingVolume = $0 })
        }
    }

    private var imagesCard: some View {
        Card(title: "Imagens", symbol: "square.stack.3d.up", accent: .docker) {
            let images = showAllImages ? docker.images : Array(docker.images.prefix(8))
            ForEach(images) { image in
                HStack(spacing: 10) {
                    Image(systemName: image.isDangling ? "questionmark.square.dashed" : "square.stack.3d.up.fill")
                        .foregroundStyle(Accent.docker.gradient)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(image.name).lineLimit(1).truncationMode(.middle)
                        Text("criada \(image.created)").font(.caption2).foregroundStyle(.tertiary)
                    }
                    if image.isDangling { Pill(text: "órfã", color: .green) }
                    else if image.containers == 0 { Pill(text: "sem uso", color: .orange) }
                    Spacer()
                    Text(Fmt.disk(image.size)).monospacedDigit().font(.callout.weight(.semibold))
                    Button {
                        pendingImage = image
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .disabled(!image.isUnused || docker.isLoading || docker.busyAction != nil)
                    .help(image.containers < 0 ? "Uso da imagem não confirmado" : (image.isUnused ? "Remover imagem" : "Em uso por um container"))
                }
                .padding(.vertical, 2)
            }
            if docker.images.count > 8 {
                Button(showAllImages ? "Mostrar menos" : "Mostrar todas as \(docker.images.count)") { showAllImages.toggle() }
                    .buttonStyle(.link)
            }
        }
    }
}

private struct ProjectCard: View {
    let project: DockerProject
    let actionsDisabled: Bool
    let onStart: () -> Void
    let onStop: () -> Void
    let onDown: () -> Void
    let onToggle: (DockerContainer) -> Void
    let onRemoveVolume: (DockerVolume) -> Void
    @State private var expanded = false

    var body: some View {
        Card {
            HStack(spacing: 12) {
                IconBadge(symbol: project.isLoose ? "shippingbox" : "square.stack.3d.forward.dottedline", accent: .docker, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(.headline)
                    Text(project.workingDirectory.map(Fmt.shortPath) ?? "\(project.containers.count) containers")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                if project.running > 0 {
                    Pill(text: "\(project.running) rodando", color: .green, symbol: "circle.fill")
                } else if !project.containers.isEmpty {
                    Pill(text: "parado", color: .secondary)
                }
                Spacer()
                Text(Fmt.disk(project.totalSize)).font(.title3.weight(.semibold)).monospacedDigit()
                Menu {
                    if project.running > 0 { Button("Parar", action: onStop) }
                    if project.running < project.containers.count { Button("Iniciar", action: onStart) }
                    if project.canDown, !project.containers.isEmpty { Button("Remover containers (mantém dados)…", action: onDown) }
                    if let folder = project.workingDirectory {
                        Divider()
                        Button("Abrir pasta do projeto") { NSWorkspace.shared.open(URL(fileURLWithPath: folder)) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .disabled(actionsDisabled)
                .fixedSize()
                Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                    Image(systemName: "chevron.down").rotationEffect(.degrees(expanded ? 0 : -90))
                }
                .buttonStyle(.borderless)
            }

            if project.totalSize > 0 {
                SegmentBar(segments: [
                    .init(label: "Containers", value: Double(project.containerSize), color: Color(hex: 0x1D63ED), detail: Fmt.disk(project.containerSize)),
                    .init(label: "Imagens", value: Double(project.imageSize), color: Color(hex: 0x38BDF8), detail: Fmt.disk(project.imageSize)),
                    .init(label: "Volumes (dados)", value: Double(project.volumeSize), color: Color(hex: 0xA855F7), detail: Fmt.disk(project.volumeSize)),
                ], height: 8)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(project.containers) { container in
                        HStack(spacing: 10) {
                            Circle().fill(container.isRunning ? Color.green : Color.secondary.opacity(0.5)).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(container.service ?? container.name).font(.callout.weight(.medium))
                                Text("\(container.image) · \(container.status)").font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                            }
                            ForEach(container.hostPorts, id: \.self) { port in
                                Pill(text: ":\(port)", color: .indigo)
                            }
                            Spacer()
                            Text(Fmt.disk(container.size)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            Button { onToggle(container) } label: {
                                Image(systemName: container.isRunning ? "stop.fill" : "play.fill")
                            }
                            .buttonStyle(.borderless)
                            .disabled(actionsDisabled)
                            .help(container.isRunning ? "Parar" : "Iniciar")
                        }
                    }
                    if !project.volumes.isEmpty {
                        Divider().opacity(0.4)
                        ForEach(project.volumes) { volume in
                            HStack(spacing: 10) {
                                Image(systemName: "cylinder.split.1x2").foregroundStyle(.purple)
                                Text(volume.name).font(.callout).lineLimit(1).truncationMode(.middle)
                                if volume.isUnused { Pill(text: "sem container", color: .orange) }
                                Spacer()
                                Text(volume.hasUsageData ? Fmt.disk(volume.size) : "—").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                Button { onRemoveVolume(volume) } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless)
                                    .disabled(!volume.isUnused || actionsDisabled)
                                    .help(!volume.hasUsageData ? "Uso do volume não confirmado" : (volume.isUnused ? "Apagar volume e os dados" : "Em uso por um container"))
                            }
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

/// One button that frees space without risking anything you use.
struct DockerSafeCleanCard: View {
    @Environment(DockerStore.self) private var docker
    @Environment(SystemMonitor.self) private var system
    @State private var confirmDeep = false
    @State private var confirmSafe = false
    @State private var reviewed: [DockerCleanupCandidate] = []
    @State private var result: String?
    @State private var working = false

    var body: some View {
        Card(padding: 18) {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 26)).foregroundStyle(Color(hex: 0x2FBF8F))
                VStack(alignment: .leading, spacing: 8) {
                    Text("Limpeza segura").font(.title3.weight(.semibold))
                    Text(docker.safeReclaimable > 0
                         ? "Dá para recuperar cerca de **\(Fmt.disk(docker.safeReclaimable))** sem perder nada que tu usas."
                         : "Nada sobrando no cache de build nem em imagens órfãs agora.")
                        .font(.callout)
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Remove: cache de build sem uso e imagens sem nome que nada usa", systemImage: "minus.circle")
                        Label("Nunca mexe em: volumes (bancos, uploads), containers rodando, imagens em uso", systemImage: "lock.fill")
                        Label("Próximo build pode demorar um pouco mais na primeira vez", systemImage: "clock")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Button {
                            confirmSafe = true
                        } label: {
                            Label(working ? "Limpando…" : "Limpar com segurança…", systemImage: "sparkles")
                        }
                        .buttonStyle(.borderedProminent).tint(Color(hex: 0x2FBF8F))
                        .disabled(working || docker.busyAction != nil)
                        if !docker.deepCandidates.isEmpty {
                            Button("Limpar mais fundo (\(Fmt.disk(docker.deepReclaimable)))…") { reviewed = docker.deepCandidates; confirmDeep = true }
                                .disabled(working || docker.busyAction != nil)
                        }
                        if working, let busy = docker.busyAction {
                            ProgressView().controlSize(.small)
                            Text(busy).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let result {
                        Label(result, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .confirmationDialog("Fazer a limpeza segura do Docker?", isPresented: $confirmSafe) {
            Button("Limpar", role: .destructive) {
                Task { working = true; result = await docker.safeClean(); system.refreshDisk(); working = false }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Sai o cache de build e \(docker.count(.danglingImages)) imagem(ns) órfã(s). O Docker apaga na hora, sem passar pela Lixeira. Volumes, containers e imagens em uso ficam.")
        }
        .confirmationDialog("Limpar mais fundo?", isPresented: $confirmDeep) {
            Button("Remover estes \(reviewed.count) itens", role: .destructive) {
                let items = reviewed
                Task { working = true; result = await docker.deepClean(items); system.refreshDisk(); working = false }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Sai: \(reviewed.prefix(8).map(\.name).joined(separator: ", "))\(reviewed.count > 8 ? " e mais \(reviewed.count - 8)" : ""). O que foi gravado dentro de um container parado se perde; imagens podem ser baixadas ou geradas de novo. Volumes (com bancos de dados) NÃO são apagados.")
        }
    }
}
