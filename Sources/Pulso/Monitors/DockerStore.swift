import AppKit
import Observation

struct DockerContainer: Identifiable, Hashable {
    let id: String
    let name: String
    let image: String
    let state: String
    let status: String
    let ports: String
    let project: String?
    let service: String?
    let workingDirectory: String?
    let configFiles: [String]
    var size: Int64

    var isRunning: Bool { state == "running" }
    var isCertainlyStopped: Bool { ["exited", "created", "dead"].contains(state.lowercased()) }

    /// Host ports this container publishes, e.g. "0.0.0.0:5432->5432/tcp" → 5432.
    var hostPorts: [Int] {
        publishedPorts(tcpOnly: false)
    }

    func publishedPorts(tcpOnly: Bool) -> [Int] {
        ports.split(separator: ",").flatMap { entry -> [Int] in
            let mapping = entry.trimmingCharacters(in: .whitespaces)
            guard let arrow = mapping.range(of: "->"),
                  !tcpOnly || mapping.hasSuffix("/tcp") else { return [] }
            let host = mapping[..<arrow.lowerBound]
            guard let colon = host.lastIndex(of: ":") else { return [] }
            let bounds = host[host.index(after: colon)...].split(separator: "-", omittingEmptySubsequences: false)
            guard bounds.count == 1 || bounds.count == 2,
                  let first = Int(bounds[0]), let last = Int(bounds[bounds.count - 1]),
                  (1...65535).contains(first), (first...65535).contains(last) else { return [] }
            return Array(first...last)
        }.uniqued()
    }
}

struct DockerImage: Identifiable, Hashable {
    let id: String
    let repository: String
    let tag: String
    let size: Int64
    let uniqueSize: Int64
    let containers: Int
    let created: String

    var name: String { repository == "<none>" ? "<sem nome> \(id.prefix(12))" : "\(repository):\(tag)" }
    var isDangling: Bool { repository == "<none>" }
    var isUnused: Bool { containers == 0 }
}

struct DockerVolume: Identifiable, Hashable {
    let name: String
    let size: Int64
    let links: Int
    let project: String?

    var id: String { name }
    var isUnused: Bool { links == 0 }
    var hasUsageData: Bool { links >= 0 }
    /// Volumes made without a name (a 64-character hash) — Docker's "anonymous" volumes.
    var isAnonymous: Bool { name.count == 64 && name.allSatisfy(\.isHexDigit) }
}

struct DockerSummaryRow: Identifiable {
    let type: String
    let total: Int
    let active: Int
    let size: Int64
    let reclaimable: Int64
    var id: String { type }

    var label: String {
        switch type {
        case "Images": "Imagens"
        case "Containers": "Containers"
        case "Local Volumes": "Volumes"
        case "Build Cache": "Cache de build"
        default: type
        }
    }
}

struct DockerProject: Identifiable {
    let name: String
    let workingDirectory: String?
    let containers: [DockerContainer]
    let volumes: [DockerVolume]
    let images: [DockerImage]

    var id: String { name }
    var isLoose: Bool { name == DockerStore.looseProject }
    var running: Int { containers.filter(\.isRunning).count }
    var composeFiles: [String] { containers.first { !$0.configFiles.isEmpty }?.configFiles ?? [] }
    var canDown: Bool {
        guard !isLoose, let folder = workingDirectory, folder.hasPrefix("/"), !composeFiles.isEmpty else { return false }
        return composeFiles.allSatisfy { $0.hasPrefix("/") && FileManager.default.isReadableFile(atPath: $0) }
    }
    var containerSize: Int64 { containers.reduce(0) { $0 + $1.size } }
    var volumeSize: Int64 { volumes.reduce(0) { $0 + $1.size } }
    var imageSize: Int64 { images.reduce(0) { $0 + $1.size } }
    var totalSize: Int64 { containerSize + volumeSize + imageSize }
}

enum DockerStatus: Equatable {
    case unknown
    case checking
    case notInstalled
    case notResponding(String)
    case running(version: String)
}

enum DockerCleanup: String, CaseIterable, Identifiable {
    case buildCache, danglingImages, stoppedContainers, unusedImages, unusedVolumes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .buildCache: "Cache de build"
        case .danglingImages: "Imagens órfãs"
        case .stoppedContainers: "Containers parados"
        case .unusedImages: "Imagens com tag sem uso"
        case .unusedVolumes: "Volumes sem container"
        }
    }

    var detail: String {
        switch self {
        case .buildCache:
            "Registros sem uso no momento. Ao remover cache, os próximos builds podem demorar mais."
        case .danglingImages:
            "Imagens sem tag e sem referência de containers. Camadas compartilhadas podem continuar no disco."
        case .stoppedContainers:
            "Remover um container apaga os dados gravados nele fora dos volumes. Não inclui pausados nem reiniciando."
        case .unusedImages:
            "Nenhum container referencia essas imagens. Você pode precisar baixá-las ou reconstruí-las."
        case .unusedVolumes:
            "Sem container não quer dizer descartável. Estes volumes podem guardar bancos, uploads ou outros dados."
        }
    }

    var safety: Safety {
        switch self {
        case .buildCache, .danglingImages: .safe
        case .stoppedContainers, .unusedImages: .review
        case .unusedVolumes: .caution
        }
    }

    var symbol: String {
        switch self {
        case .buildCache: "hammer"
        case .danglingImages: "square.dashed"
        case .stoppedContainers: "shippingbox"
        case .unusedImages: "square.stack.3d.up"
        case .unusedVolumes: "cylinder"
        }
    }
}

struct DockerBuildCache: Identifiable {
    let id: String
    let kind: String
    let size: Int64?
    let inUse: Bool?
    let shared: Bool?

    nonisolated static func parse(_ row: [String: Any]) -> DockerBuildCache? {
        let id = row.string("ID")
        guard !id.isEmpty else { return nil }
        return DockerBuildCache(id: id, kind: row.string("CacheType"),
                                size: DockerStore.parseMeasuredSize(row.string("Size")),
                                inUse: flag(row.string("InUse")), shared: flag(row.string("Shared")))
    }

    private static func flag(_ value: String) -> Bool? {
        switch value.lowercased() {
        case "true", "1": true
        case "false", "0": false
        default: nil
        }
    }
}

struct DockerCleanupCandidate: Identifiable {
    let id: String
    let name: String
    let detail: String
    let size: Int64?
    let kind: DockerCleanup
}

enum DockerReviewFocus {
    /// Highlight a measured candidate to review, never a sum or a cleanup promise.
    static func choose(from entries: [DockerCleanupCandidate]) -> DockerCleanupCandidate? {
        entries.filter {
            ($0.kind == .buildCache || $0.kind == .danglingImages) && ($0.size ?? 0) > 0
        }.sorted {
            let lhs = $0.size ?? 0
            let rhs = $1.size ?? 0
            if lhs != rhs { return lhs > rhs }
            if $0.kind != $1.kind { return $0.kind == .buildCache }
            return $0.id < $1.id
        }.first
    }
}

@Observable @MainActor
final class DockerStore {
    nonisolated static let looseProject = "Containers avulsos"

    private(set) var status: DockerStatus = .unknown
    private(set) var summary: [DockerSummaryRow] = []
    private(set) var containers: [DockerContainer] = []
    private(set) var images: [DockerImage] = []
    private(set) var volumes: [DockerVolume] = []
    private(set) var buildCache: [DockerBuildCache]?
    @ObservationIgnored private var measuredContainerSizes: [String: Int64] = [:]
    @ObservationIgnored private var measuredImageSizes: [String: Int64] = [:]
    @ObservationIgnored private var measuredVolumeSizes: [String: Int64] = [:]
    private(set) var diskImageSize: Int64?
    private(set) var isLoading = false
    private(set) var isLoadingSizes = false
    private(set) var inventoryWarning: String?
    private(set) var usageWarning: String?
    private(set) var hasUsageDetails = false
    private(set) var lastUpdate: Date?
    var busyAction: String?
    var message: String?

    @ObservationIgnored private(set) var cli: String?
    @ObservationIgnored private let executableOverride: String?

    init(executableOverride: String? = nil) {
        self.executableOverride = executableOverride
    }

    // MARK: Derived

    var projects: [DockerProject] {
        let grouped = Dictionary(grouping: containers) { $0.project ?? Self.looseProject }
        var names = Set(grouped.keys)
        for volume in volumes { names.insert(volume.project ?? Self.looseProject) }
        return names.map { name in
            let projectContainers = grouped[name] ?? []
            let imageNames = Set(projectContainers.map(\.image))
            return DockerProject(
                name: name,
                workingDirectory: projectContainers.compactMap(\.workingDirectory).first,
                containers: projectContainers.sorted { $0.name < $1.name },
                volumes: volumes.filter { ($0.project ?? Self.looseProject) == name },
                images: images.filter { imageNames.contains($0.name) || imageNames.contains($0.id) || imageNames.contains($0.repository) }
            )
        }
        .sorted {
            if $0.isLoose != $1.isLoose { return !$0.isLoose }
            return $0.totalSize > $1.totalSize
        }
    }

    var portMap: [Int: DockerContainer] {
        var map: [Int: DockerContainer] = [:]
        for container in containers where container.isRunning {
            for port in container.publishedPorts(tcpOnly: true) { map[port] = container }
        }
        return map
    }

    var totalSize: Int64 { summary.reduce(0) { $0 + $1.size } }
    var totalReclaimable: Int64 { summary.reduce(0) { $0 + $1.reclaimable } }

    func candidates(_ kind: DockerCleanup) -> [DockerCleanupCandidate]? {
        guard hasUsageDetails, inventoryWarning == nil else { return nil }
        let entries: [DockerCleanupCandidate]
        switch kind {
        case .buildCache:
            guard let buildCache, buildCache.allSatisfy({ $0.inUse != nil }) else { return nil }
            entries = buildCache.filter { $0.inUse == false }.map { entry in
                let description = entry.kind.isEmpty ? "Registro de build" : entry.kind
                return .init(id: entry.id, name: entry.id, detail: entry.shared == true ? "\(description) · compartilhado" : description,
                             size: entry.size, kind: kind)
            }
        case .danglingImages, .unusedImages:
            guard images.allSatisfy({ $0.containers >= 0 }) else { return nil }
            let dangling = kind == .danglingImages
            entries = images.filter { $0.isUnused && $0.isDangling == dangling }.map { image in
                .init(id: image.id, name: image.name, detail: "Sem referência de containers",
                      size: measuredImageSizes[Self.shortID(image.id)], kind: kind)
            }
        case .stoppedContainers:
            guard containers.allSatisfy({ !$0.state.isEmpty }) else { return nil }
            entries = containers.filter(\.isCertainlyStopped).map { container in
                .init(id: container.id, name: container.name,
                      detail: [container.project, container.image, container.status].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                      size: measuredContainerSizes[Self.shortID(container.id)], kind: kind)
            }
        case .unusedVolumes:
            guard volumes.allSatisfy(\.hasUsageData) else { return nil }
            entries = volumes.filter(\.isUnused).map { volume in
                .init(id: volume.id, name: volume.name,
                      detail: [volume.project, volume.isAnonymous ? "Nome gerado pelo Docker" : "Volume nomeado"].compactMap { $0 }.joined(separator: " · "),
                      size: measuredVolumeSizes[volume.name], kind: kind)
            }
        }
        return entries.sorted {
            if $0.size != $1.size { return ($0.size ?? -1) > ($1.size ?? -1) }
            return $0.name < $1.name
        }
    }

    var reviewFocus: DockerCleanupCandidate? {
        guard case .running = status, !isLoading, busyAction == nil else { return nil }
        return DockerReviewFocus.choose(from:
            (candidates(.buildCache) ?? []) + (candidates(.danglingImages) ?? []))
    }

    func count(_ kind: DockerCleanup) -> Int { candidates(kind)?.count ?? 0 }

    /// Avoid running a global prune against objects not shown in the review.
    func removeReviewed(_ entry: DockerCleanupCandidate) async {
        guard candidates(entry.kind)?.contains(where: { $0.id == entry.id }) == true,
              !entry.id.isEmpty, !entry.id.hasPrefix("-") else { return }
        switch entry.kind {
        case .buildCache: return
        case .danglingImages, .unusedImages:
            await run(["image", "rm", entry.id], label: "Remover imagem")
        case .stoppedContainers:
            await run(["container", "rm", entry.id], label: "Remover container")
        case .unusedVolumes:
            // Sensitive data is intentionally reviewed here, never removed from this list.
            return
        }
    }

    // MARK: Loading

    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        diskImageSize = Self.dockerDiskImageSize()

        cli = executableOverride ?? Shell.which("docker", extra: [
            NSHomeDirectory() + "/.docker/bin/docker",
            NSHomeDirectory() + "/.orbstack/bin/docker",
            "/Applications/Docker.app/Contents/Resources/bin/docker",
        ])
        guard let cli else {
            clearSnapshot()
            status = .notInstalled
            return
        }
        if case .running = status {} else { status = .checking }

        let version = await Shell.run(cli, ["version", "--format", "{{.Server.Version}}"], timeout: 8)
        let server = version.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard version.ok, !server.isEmpty, server != "<no value>" else {
            clearSnapshot()
            status = .notResponding(version.timedOut
                ? "O motor do Docker não respondeu a tempo. Confirme que ele está pronto e tente atualizar."
                : (version.errorMessage.isEmpty ? "O cliente não recebeu a versão do motor." : version.errorMessage))
            return
        }
        status = .running(version: server)
        clearSnapshot()

        async let ps = Shell.run(cli, ["ps", "-a", "--format", "{{json .}}"], timeout: 15)
        async let volumeList = Shell.run(cli, ["volume", "ls", "--format", "{{json .}}"], timeout: 15)
        async let imageList = Shell.run(cli, ["images", "--format", "{{json .}}"], timeout: 15)
        let (psResult, volumeResult, imageResult) = await (ps, volumeList, imageList)

        var unavailable: [String] = []
        if psResult.ok, let rows = Self.decodedLines(psResult.stdout) {
            containers = rows.compactMap { row in
                row.string("ID").isEmpty ? nil : Self.container(from: row, size: [:])
            }
        } else { unavailable.append("containers") }

        if volumeResult.ok, let rows = Self.decodedLines(volumeResult.stdout) {
            volumes = rows.compactMap { json in
                let name = json.string("Name")
                guard !name.isEmpty else { return nil }
                return DockerVolume(name: name, size: 0, links: -1,
                                    project: Self.labels(json.string("Labels"))["com.docker.compose.project"])
            }
        } else { unavailable.append("volumes") }

        if imageResult.ok, let rows = Self.decodedLines(imageResult.stdout) {
            images = Self.parseImages(rows, detailed: false)
        } else { unavailable.append("imagens") }

        if !unavailable.isEmpty {
            inventoryWarning = "Não foi possível carregar: \(unavailable.joined(separator: ", "))."
        }
        lastUpdate = Date()
        await loadSizes(cli: cli)
    }

    private func clearSnapshot() {
        summary = []
        containers = []
        images = []
        volumes = []
        buildCache = nil
        measuredContainerSizes = [:]
        measuredImageSizes = [:]
        measuredVolumeSizes = [:]
        inventoryWarning = nil
        usageWarning = nil
        hasUsageDetails = false
        lastUpdate = nil
    }

    /// Publish the summary as soon as it comes back, without waiting for per-item sizes.
    private func loadSizes(cli: String) async {
        isLoadingSizes = true
        defer { isLoadingSizes = false }
        async let dfSummary = Shell.run(cli, ["system", "df", "--format", "{{json .}}"], timeout: 45)
        async let dfVerbose = Shell.run(cli, ["system", "df", "-v", "--format", "{{json .}}"], timeout: 60)

        let summaryResult = await dfSummary
        if summaryResult.ok, let rows = Self.decodedLines(summaryResult.stdout), !rows.isEmpty {
            summary = rows.compactMap { json in
                let type = json.string("Type")
                guard !type.isEmpty else { return nil }
                return DockerSummaryRow(type: type, total: Int(json.string("TotalCount")) ?? 0,
                                        active: Int(json.string("Active")) ?? 0, size: Self.parseSize(json.string("Size")),
                                        reclaimable: Self.parseSize(json.string("Reclaimable")))
            }
        }

        let verboseResult = await dfVerbose
        guard verboseResult.ok,
              let data = verboseResult.stdout.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let imageRows = root["Images"] as? [[String: Any]],
              let containerRows = root["Containers"] as? [[String: Any]],
              let volumeRows = root["Volumes"] as? [[String: Any]] else {
            usageWarning = "O Docker não retornou os tamanhos detalhados. A lista continua disponível; atualizar pode recuperar os dados."
            return
        }

        images = Self.parseImages(imageRows, detailed: true)
        for json in imageRows {
            let id = Self.shortID(json.string("ID"))
            if !id.isEmpty, let size = Self.parseMeasuredSize(json.string("UniqueSize")) {
                measuredImageSizes[id] = size
            }
        }
        var sizes: [String: Int64] = [:]
        for json in containerRows {
            let id = Self.shortID(json.string("ID"))
            if !id.isEmpty, let size = Self.parseMeasuredSize(json.string("Size")) { sizes[id] = size }
        }
        measuredContainerSizes = sizes
        containers = containers.map { container in
            var copy = container
            copy.size = sizes[Self.shortID(container.id)] ?? container.size
            return copy
        }

        var info: [String: (Int64, Int)] = [:]
        for json in volumeRows {
            let name = json.string("Name")
            if !name.isEmpty {
                let size = Self.parseMeasuredSize(json.string("Size"))
                measuredVolumeSizes[name] = size
                info[name] = (size ?? 0, Int(json.string("Links")) ?? -1)
            }
        }
        volumes = volumes.map { volume in
            guard let (size, links) = info[volume.name] else { return volume }
            return DockerVolume(name: volume.name, size: size, links: links, project: volume.project)
        }
        .sorted { $0.size > $1.size }

        if let list = root["BuildCache"] as? [[String: Any]] {
            let parsed = list.compactMap(DockerBuildCache.parse)
            if parsed.count == list.count { buildCache = parsed }
        }
        hasUsageDetails = true
        if summary.isEmpty { usageWarning = "O resumo de espaço do Docker não está disponível." }
        lastUpdate = Date()
    }

    // MARK: Actions

    @discardableResult
    func run(_ arguments: [String], label: String, timeout: TimeInterval = 300) async -> ShellResult? {
        guard let cli, case .running = status, busyAction == nil, !isLoading else { return nil }
        busyAction = label
        defer { busyAction = nil }
        let result = await Shell.run(cli, arguments, timeout: timeout)
        if result.ok {
            let reclaimed = result.stdout.split(separator: "\n").last { $0.contains("reclaimed space") }
            message = reclaimed.map { "\(label): \($0.replacingOccurrences(of: "Total reclaimed space:", with: "espaço liberado:"))" }
                ?? "\(label): concluído."
        } else {
            message = "\(label): \(result.errorMessage)"
        }
        images = []
        await refresh()
        return result
    }

    /// What the safe cleanup can give back: unused build cache + images nothing points to.
    var safeReclaimable: Int64 {
        let cache = summary.first { $0.type.lowercased().contains("build") }?.reclaimable ?? 0
        return cache + (candidates(.danglingImages) ?? []).reduce(Int64(0)) { $0 + ($1.size ?? 0) }
    }

    /// Stopped containers and images no container uses, exactly the ones the confirmation shows.
    var deepCandidates: [DockerCleanupCandidate] { (candidates(.stoppedContainers) ?? []) + (candidates(.unusedImages) ?? []) }
    var deepReclaimable: Int64 { deepCandidates.reduce(0) { $0 + ($1.size ?? 0) } }

    /// Never touches volumes, running containers or images in use.
    func safeClean() async -> String {
        let before = diskImageSize
        let dangling = candidates(.danglingImages) ?? []
        var parts: [String] = []
        if let r = await run(["builder", "prune", "-a", "-f"], label: "Limpando cache de build"), r.ok { parts.append("cache de build") }
        let removed = await removeListed(dangling, command: ["image", "rm"], label: "Removendo imagens órfãs")
        if removed > 0 { parts.append("\(removed) imagem(ns) órfã(s)") }
        await refresh()
        return summaryText(parts, before: before)
    }

    /// Removes only what the person saw and confirmed. A global prune could take things created since then.
    func deepClean(_ reviewed: [DockerCleanupCandidate]) async -> String {
        let before = diskImageSize
        var parts: [String] = []
        let containers = await removeListed(reviewed.filter { $0.kind == .stoppedContainers }, command: ["container", "rm"], label: "Removendo containers parados")
        if containers > 0 { parts.append("\(containers) container(s) parado(s)") }
        let images = await removeListed(reviewed.filter { $0.kind == .unusedImages }, command: ["image", "rm"], label: "Removendo imagens sem uso")
        if images > 0 { parts.append("\(images) imagem(ns) sem uso") }
        await refresh()
        return summaryText(parts, before: before)
    }

    /// Without `-f`, Docker itself refuses anything that came into use meanwhile. Returns how many were removed.
    private func removeListed(_ entries: [DockerCleanupCandidate], command: [String], label: String) async -> Int {
        guard let cli, case .running = status, busyAction == nil else { return 0 }
        busyAction = label
        defer { busyAction = nil }
        var removed = 0
        for entry in entries where !entry.id.isEmpty && !entry.id.hasPrefix("-") {
            if await Shell.run(cli, command + [entry.id], timeout: 120).ok { removed += 1 }
        }
        return removed
    }

    private func summaryText(_ parts: [String], before: Int64?) -> String {
        guard !parts.isEmpty else { return message ?? "Não deu para limpar agora. O Docker está rodando?" }
        var text = "Limpei: " + parts.joined(separator: ", ") + "."
        if let before, let after = diskImageSize, before > after {
            text += " O disco virtual já encolheu \(Fmt.disk(before - after))."
        } else {
            text += " O Docker devolve o espaço ao Mac aos poucos; se o disco virtual não encolher em alguns minutos, reinicie o Docker."
        }
        message = text
        return text
    }

    func cleanDanglingBuildCache() async {
        guard count(.buildCache) > 0 else { return }
        await run(["builder", "prune", "-f"], label: "Limpar cache órfão")
    }

    func stop(project: DockerProject) async {
        let ids = project.containers.filter(\.isRunning).map(\.id)
        guard !ids.isEmpty else { return }
        await run(["stop"] + ids, label: "Parar \(project.name)")
    }

    func start(project: DockerProject) async {
        let ids = project.containers.filter { !$0.isRunning }.map(\.id)
        guard !ids.isEmpty else { return }
        await run(["start"] + ids, label: "Iniciar \(project.name)")
    }

    /// Use the recorded local Compose files rather than searching HealthCheck's working directory.
    func down(project: DockerProject) async {
        guard project.canDown, let folder = project.workingDirectory else { return }
        let files = project.composeFiles.flatMap { ["--file", $0] }
        await run(["compose", "--project-directory", folder, "--project-name", project.name] + files + ["down"],
                  label: "Remover containers de \(project.name)")
    }

    func remove(image: DockerImage) async {
        guard image.isUnused else { return }
        await run(["rmi", image.id], label: "Remover \(image.name)")
    }

    func remove(volume: DockerVolume) async {
        guard volume.isUnused else { return }
        await run(["volume", "rm", volume.name], label: "Remover volume \(volume.name.prefix(20))")
    }

    func toggle(container: DockerContainer) async {
        await run([container.isRunning ? "stop" : "start", container.id],
                  label: (container.isRunning ? "Parar " : "Iniciar ") + container.name)
    }

    func remove(container: DockerContainer) async {
        await run(["rm", container.id], label: "Remover \(container.name)")
    }

    func openDockerDesktop() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.docker.docker") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    /// Quits Docker Desktop and opens it again — the usual cure when the engine stops answering.
    func restartDockerDesktop() async {
        busyAction = "Reiniciando o Docker"
        defer { busyAction = nil }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.docker.docker") {
            app.terminate()
        }
        try? await Task.sleep(for: .seconds(6))
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.docker.docker") {
            app.forceTerminate()
        }
        _ = await Shell.run("/usr/bin/pkill", ["-x", "com.docker.backend"], timeout: 5)
        try? await Task.sleep(for: .seconds(2))
        openDockerDesktop()
        message = "Docker Desktop reaberto. Pode levar um minuto para o motor voltar."
        try? await Task.sleep(for: .seconds(25))
        await refresh()
    }

    // MARK: Parsing

    nonisolated static func dockerDiskImageSize() -> Int64? {
        let candidates = [
            NSHomeDirectory() + "/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw",
            NSHomeDirectory() + "/Library/Containers/com.docker.docker/Data/vms/0/Docker.raw",
        ]
        for path in candidates {
            let url = URL(fileURLWithPath: path)
            if let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]),
               let size = values.totalFileAllocatedSize {
                return Int64(size)
            }
        }
        return nil
    }

    nonisolated static func decodedLines(_ output: String) -> [[String: Any]]? {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return [] }
        if text.hasPrefix("[") {
            return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [[String: Any]]
        }
        var result: [[String: Any]] = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard let row = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return nil }
            result.append(row)
        }
        return result
    }

    nonisolated static func shortID(_ id: String) -> String {
        String((id.hasPrefix("sha256:") ? id.dropFirst(7) : id[...]).prefix(12))
    }

    nonisolated static func parseImages(_ rows: [[String: Any]], detailed: Bool) -> [DockerImage] {
        var images: [String: DockerImage] = [:]
        for row in rows {
            let id = row.string("ID")
            guard !id.isEmpty else { continue }
            let image = DockerImage(id: id, repository: row.string("Repository"), tag: row.string("Tag"),
                                    size: parseSize(row.string("Size")), uniqueSize: detailed ? parseSize(row.string("UniqueSize")) : 0,
                                    containers: detailed ? (Int(row.string("Containers")) ?? -1) : -1,
                                    created: row.string("CreatedSince"))
            let key = shortID(id)
            if images[key] == nil || images[key]?.isDangling == true { images[key] = image }
        }
        return images.values.sorted { ($0.size, $0.name) > ($1.size, $1.name) }
    }

    nonisolated static func container(from json: [String: Any], size: [String: Int64]) -> DockerContainer {
        let labels = labels(json.string("Labels"))
        let id = json.string("ID")
        return DockerContainer(
            id: id,
            name: json.string("Names"),
            image: json.string("Image"),
            state: json.string("State"),
            status: json.string("Status"),
            ports: json.string("Ports"),
            project: labels["com.docker.compose.project"],
            service: labels["com.docker.compose.service"],
            workingDirectory: labels["com.docker.compose.project.working_dir"],
            configFiles: labels["com.docker.compose.project.config_files"]?.components(separatedBy: ",") ?? [],
            size: size[id] ?? 0
        )
    }

    nonisolated static func labels(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        let boundary = try! NSRegularExpression(pattern: ",(?=[A-Za-z0-9_.:/-]+=)")
        var start = text.startIndex
        for match in boundary.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let separator = Range(match.range, in: text) else { continue }
            let pair = text[start..<separator.lowerBound].split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if pair.count == 2 { result[String(pair[0])] = String(pair[1]) }
            start = separator.upperBound
        }
        let pair = text[start...].split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        if pair.count == 2 { result[String(pair[0])] = String(pair[1]) }
        return result
    }

    /// Docker prints sizes like "1.23GB", "512kB" or "12.3MB (virtual 1.2GB)", in powers of 1000.
    nonisolated static func parseSize(_ text: String) -> Int64 {
        parseMeasuredSize(text) ?? 0
    }

    nonisolated static func parseMeasuredSize(_ text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = trimmed.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        let suffix = trimmed.dropFirst(number.count).drop(while: \.isWhitespace)
        let unit = suffix.prefix(while: \.isLetter).uppercased()
        guard let value = Double(number) else { return nil }
        let multiplier: Double = switch unit {
        case "KB": 1e3
        case "MB": 1e6
        case "GB": 1e9
        case "TB": 1e12
        case "PB": 1e15
        case "KIB": 1_024
        case "MIB": 1_048_576
        case "GIB": 1_073_741_824
        case "TIB": 1_099_511_627_776
        case "B", "": 1
        default: -1
        }
        guard multiplier > 0 else { return nil }
        let bytes = value * multiplier
        guard bytes.isFinite, bytes >= 0, bytes < Double(Int64.max) else { return nil }
        return Int64(bytes.rounded())
    }
}

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String {
        if let value = self[key] as? String { return value }
        if let value = self[key] as? NSNumber { return value.stringValue }
        return ""
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
