import AppKit
import Foundation
import Observation

/// One problem (or good news) found by the diagnóstico, with what to do about it.
struct Finding: Identifiable, Hashable, Sendable {
    enum Level: Int, Comparable, Sendable {
        case good = 0, tip = 1, warning = 2, critical = 3
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }
    let id: String
    let level: Level
    let symbol: String
    let title: String
    let detail: String
    var actions: [TriAction] = []
}

/// Safe things the user can trigger from a finding or from a Doc answer. Nothing runs without a click,
/// and anything that deletes or quits asks first.
enum TriAction: Hashable, Sendable, Identifiable {
    case openPane(String)
    case settings(String)
    case reveal(String)
    case emptyTrash
    case scanCleanup
    case restartDocker
    case quitApp(String)
    case runCheckup

    var id: String { "\(self)" }

    var label: String {
        switch self {
        case .openPane(let pane): "Abrir \(Pane(rawValue: pane)?.title ?? pane)"
        case .settings(let which): "Abrir Ajustes: \(TriAction.settingsTitle[which] ?? "Sistema")"
        case .reveal(let path): "Mostrar \((path as NSString).lastPathComponent) no Finder"
        case .emptyTrash: "Esvaziar a Lixeira"
        case .scanCleanup: "Procurar o que limpar"
        case .restartDocker: "Reiniciar o Docker"
        case .quitApp(let name): "Fechar \(name)"
        case .runCheckup: "Fazer diagnóstico completo"
        }
    }

    var symbol: String {
        switch self {
        case .openPane: "arrow.right.circle"
        case .settings: "gearshape"
        case .reveal: "folder"
        case .emptyTrash: "trash"
        case .scanCleanup: "sparkles"
        case .restartDocker: "arrow.clockwise"
        case .quitApp: "xmark.circle"
        case .runCheckup: "stethoscope"
        }
    }

    /// Needs a confirmation dialog before running.
    var confirmation: String? {
        switch self {
        case .emptyTrash: "Os arquivos da Lixeira serão apagados de vez. Não dá para desfazer."
        case .restartDocker: "Containers em execução vão parar e voltar quando o Docker subir de novo."
        case .quitApp(let name): "\(name) vai fechar normalmente; se houver algo não salvo, ele pergunta antes."
        default: nil
        }
    }

    static let settingsTitle = ["storage": "Armazenamento", "loginItems": "Itens de Início", "battery": "Bateria",
                                "notifications": "Notificações", "displays": "Telas", "spotlight": "Spotlight"]
    static let settingsURL = [
        "storage": "x-apple.systempreferences:com.apple.settings.Storage",
        "loginItems": "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
        "battery": "x-apple.systempreferences:com.apple.Battery-Settings.extension",
        "notifications": "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
        "displays": "x-apple.systempreferences:com.apple.Displays-Settings.extension",
        "spotlight": "x-apple.systempreferences:com.apple.Spotlight-Settings.extension",
    ]

    /// Parses the model's `AÇÃO:` line. Anything unknown is dropped.
    static func parse(_ raw: String) -> TriAction? {
        let value = raw.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "`*.")))
        let parts = value.split(separator: ":", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
        guard let head = parts.first?.lowercased() else { return nil }
        let arg = parts.count > 1 ? parts[1] : ""
        switch head {
        case "abrir", "tela": return Pane(rawValue: arg) != nil ? .openPane(arg) : nil
        case "ajustes": return settingsURL[arg] != nil ? .settings(arg) : nil
        case "esvaziar_lixeira": return .emptyTrash
        case "analisar_limpeza": return .scanCleanup
        case "reiniciar_docker": return .restartDocker
        case "fechar_app": return arg.isEmpty ? nil : .quitApp(arg)
        case "checkup": return .runCheckup
        case "mostrar":
            let path = (arg as NSString).expandingTildeInPath
            return path.hasPrefix(NSHomeDirectory()) && FileManager.default.fileExists(atPath: path) ? .reveal(path) : nil
        default: return nil
        }
    }
}

@Observable @MainActor
final class CheckupStore {
    static let shared = CheckupStore()

    private(set) var findings: [Finding] = []
    private(set) var sleep: SleepReport?
    private(set) var startup: [StartupItem] = []
    private(set) var hogs: [SpaceHog] = []
    private(set) var snapshots = 0
    private(set) var isRunning = false
    private(set) var progress = ""
    private(set) var lastRun: Date?

    /// 0–100, for the big ring. Each problem costs points by severity.
    var score: Int {
        let cost = findings.reduce(0) { total, finding in
            total + [0, 2, 9, 20][finding.level.rawValue]
        }
        return max(0, 100 - cost)
    }

    var problems: [Finding] { findings.filter { $0.level > .good } }

    func runIfStale(_ context: Context, maxAge: TimeInterval = 600) {
        guard !isRunning, Date().timeIntervalSince(lastRun ?? .distantPast) > maxAge else { return }
        Task { await run(context) }
    }

    struct Context {
        let system: SystemMonitor
        let processes: ProcessStore
        let docker: DockerStore
        let cleanup: CleanupStore
    }

    func run(_ context: Context) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false; progress = "" }
        progress = "Lendo sono e energia…"
        async let sleepReport = SleepReport.read()
        async let startupItems = StartupItem.scan()
        async let snapshotCount = SpaceHog.localSnapshots()
        progress = "Medindo onde está o espaço…"
        async let spaceMeasured = SpaceHog.measure()
        await context.cleanup.refreshTrashSize()
        sleep = await sleepReport
        startup = await startupItems
        snapshots = await snapshotCount
        let space = await spaceMeasured
        hogs = SpaceHog.hogs(in: space)
        let disk = await DiskReader.readInBackground()
        SpaceHistory.shared.record(SpaceSnapshot(date: Date(), capacity: disk.total, free: disk.free, swap: Int64(clamping: context.system.memory.swapTotal),
                                                 sizes: space.sizes, unread: space.unread))
        findings = build(context)
        lastRun = Date()
    }

    /// Re-evaluates the findings with the readings of now, without measuring folders again, so a solved problem
    /// (trash emptied, app closed) leaves the screen in seconds and a new one shows up.
    func refreshReadings(_ context: Context) {
        guard lastRun != nil, !isRunning else { return }
        let fresh = build(context)
        if fresh != findings { findings = fresh }
    }

    private func build(_ c: Context) -> [Finding] {
        var list: [Finding] = []
        let system = c.system

        // Disk
        let disk = system.disk
        if disk.total > 0 {
            let biggest = hogs.prefix(3).map { "\($0.name) (\(Fmt.disk($0.size)))" }.joined(separator: ", ")
            let level: Finding.Level = switch AttentionRules.diskLevel(capacity: disk.total, free: disk.free) {
            case .critical: .critical
            case .low: .warning
            case .normal: .good
            }
            list.append(Finding(
                id: "disk", level: level, symbol: "internaldrive",
                title: level == .good ? "Espaço em disco tranquilo" : level == .critical ? "Disco quase cheio: \(Fmt.disk(disk.free)) livres"
                    : "Pouco espaço no disco: \(Fmt.disk(disk.free)) livres",
                detail: level == .good ? "\(Fmt.disk(disk.free)) livres de \(Fmt.disk(disk.total))."
                    : "Com pouco espaço o macOS pode ficar lento e não conseguir atualizar." + (biggest.isEmpty ? "" : " Maiores ocupantes: \(biggest)."),
                actions: level == .good ? [] : [.openPane("spaceCheck"), .scanCleanup]))
        }
        if let trash = c.cleanup.trashSize, trash > 1_000_000_000 {
            list.append(Finding(id: "trash", level: .tip, symbol: "trash",
                                title: "A Lixeira guarda \(Fmt.disk(trash))",
                                detail: "Arquivos na Lixeira ainda ocupam o disco.", actions: [.emptyTrash]))
        }
        if let docker = hogs.first(where: { $0.path.hasSuffix("com.docker.docker") }), docker.size > 20_000_000_000 {
            list.append(Finding(id: "docker-disk", level: .tip, symbol: "shippingbox",
                                title: "Docker ocupa \(Fmt.disk(docker.size)) do disco",
                                detail: "O disco virtual do Docker cresce com o uso. A limpeza segura (cache de build, imagens sem uso) costuma devolver bastante.",
                                actions: [.openPane("docker")]))
        }
        if case .notResponding = c.docker.status {
            list.append(Finding(id: "docker-stuck", level: .warning, symbol: "exclamationmark.arrow.triangle.2.circlepath",
                                title: "Docker aberto, mas não responde",
                                detail: "O processo segura memória e CPU sem funcionar. Reiniciar costuma resolver.",
                                actions: [.restartDocker]))
        }
        if snapshots > 0 {
            list.append(Finding(id: "snapshots", level: .good, symbol: "clock.arrow.circlepath",
                                title: "\(snapshots) snapshot(s) local(is) do Time Machine",
                                detail: "Contam como “Dados do Sistema”, mas o macOS apaga sozinho quando precisa de espaço. Não precisa mexer."))
        }

        // Memory
        let memory = system.memory
        if memory.total > 0 {
            let heavy = ProcessStore.heaviestApps(c.processes.processes, limit: 3)
            let names = heavy.map { "\($0.name) (\(Fmt.memory($0.bytes)))" }.joined(separator: ", ")
            switch memory.pressure {
            case .critical:
                list.append(Finding(id: "memory", level: .critical, symbol: "memorychip",
                                    title: "Memória no limite",
                                    detail: "O Mac está usando \(Fmt.memory(memory.swapUsed)) de swap (disco no lugar da RAM), e isso deixa tudo lento. Quem mais usa: \(names).",
                                    actions: heavy.first.map { [.quitApp($0.name), .openPane("memory")] } ?? [.openPane("memory")]))
            case .warning:
                list.append(Finding(id: "memory", level: .warning, symbol: "memorychip",
                                    title: "Memória apertada (\(Fmt.memory(memory.swapUsed)) de swap)",
                                    detail: "Fechar um app pesado alivia. Quem mais usa: \(names).",
                                    actions: [.openPane("memory")]))
            case .normal where AttentionRules.swapIsHeavy(used: memory.swapUsed, total: memory.total):
                list.append(Finding(id: "memory", level: .warning, symbol: "memorychip",
                                    title: "Falta memória para tudo o que está aberto",
                                    detail: "\(Fmt.memory(memory.swapUsed)) estão no disco porque não cabem na RAM (swap). O macOS não deu alerta agora, mas trocar de app pode ficar lento. Quem mais usa: \(names).",
                                    actions: [.openPane("memory")]))
            case .normal where memory.swapUsed > 3_000_000_000:
                list.append(Finding(id: "memory", level: .tip, symbol: "memorychip",
                                    title: "Já faltou memória antes (\(Fmt.memory(memory.swapUsed)) de swap)",
                                    detail: "Agora a pressão está normal. Se o Mac ficar lento, comece por fechar um destes: \(names).",
                                    actions: [.openPane("memory")]))
            default:
                list.append(Finding(id: "memory", level: .good, symbol: "memorychip", title: "Memória folgada",
                                    detail: "Pressão de memória normal."))
            }
        }

        // CPU hogs, explained
        for process in c.processes.processes.filter({ $0.sustainedCPU && $0.cpu > 60 }).prefix(2) {
            let glossary = ProcessGlossary.explain(process.name)
            list.append(Finding(id: "cpu-\(process.pid)", level: .warning, symbol: "flame",
                                title: "\(process.name) usando \(Fmt.percent(process.cpu)) de CPU há um tempo",
                                detail: glossary.map { "\($0.what) \($0.tip)" } ?? "Gasta bateria e esquenta o Mac.",
                                actions: process.isApp && process.isMine ? [.quitApp(process.name), .openPane("processes")] : [.openPane("processes")]))
        }
        if system.thermal == .serious || system.thermal == .critical {
            list.append(Finding(id: "thermal", level: .critical, symbol: "thermometer.high", title: "Mac quente demais",
                                detail: "O macOS está reduzindo a velocidade para resfriar. Feche apps pesados e deixe a ventilação livre.",
                                actions: [.openPane("temperature")]))
        }

        // Sleep
        if let sleep {
            let blockers = sleep.relevantBlockers.filter { TriFacts.minutes($0.duration) >= 30 }
            if !blockers.isEmpty {
                list.append(Finding(id: "sleep-blockers", level: .warning, symbol: "moon.zzz",
                                    title: "\(blockers.map(\.process).joined(separator: ", ")) impede o Mac de dormir",
                                    detail: blockers.first!.explanation + " Se ele ficar assim de noite, a bateria descarrega com a tampa fechada.",
                                    actions: [.openPane("battery")]))
            }
            if sleep.darkWakes24h > 60, let perNight = sleep.dropPerNight, perNight > 5 {
                let reason = sleep.topReasons.first.map { " Motivo mais comum: \($0.0)." } ?? ""
                let drop = sleep.sleepDrop.map { " A bateria caiu \($0)% em \(Fmt.number(sleep.sleptHours)) h de sono fora da tomada." } ?? ""
                list.append(Finding(id: "dark-wakes", level: .tip, symbol: "moon.stars",
                                    title: "O Mac acordou \(sleep.darkWakes24h)× sozinho nas últimas 24 h",
                                    detail: "São despertares rápidos para rede e iCloud.\(reason)\(drop) Desligar “Despertar para acesso à rede” e Power Nap na bateria reduz isso.",
                                    actions: [.settings("battery"), .openPane("battery")]))
            }
        }

        // Battery health
        if let battery = system.battery, let capacity = battery.maximumCapacityPercent, capacity < 80 {
            list.append(Finding(id: "battery-health", level: .warning, symbol: "battery.25percent",
                                title: "Bateria com \(capacity)% da capacidade original",
                                detail: "Abaixo de 80% a Apple considera que a bateria precisa de manutenção.",
                                actions: [.openPane("battery")]))
        }

        // Startup items
        let orphans = startup.filter(\.isOrphan)
        if !orphans.isEmpty {
            let names = Array(Set(orphans.map(\.vendor))).sorted().prefix(4).joined(separator: ", ")
            list.append(Finding(id: "startup-orphans", level: .tip, symbol: "puzzlepiece.extension",
                                title: "\(orphans.count) item(ns) de início sobraram de apps removidos",
                                detail: "\(names). Não fazem nada útil e podem causar o aviso “Itens em segundo plano adicionados”.",
                                actions: [.openPane("startup")]))
        }
        let background = startup.filter { !$0.isOrphan && ($0.runsAtLoad || $0.keepsAlive) }
        if background.count > 12 {
            list.append(Finding(id: "startup-many", level: .tip, symbol: "list.bullet.indent",
                                title: "\(background.count) serviços iniciam sozinhos com o Mac",
                                detail: "Atualizadores (Google, Zoom, Adobe) e ajudantes rodam o tempo todo. Revise os que você não usa.",
                                actions: [.openPane("startup"), .settings("loginItems")]))
        }

        return list.sorted { ($0.level, $1.title) > ($1.level, $0.title) }
    }

    /// Short text version, for Doc.
    var summaryForTri: [String] {
        findings.filter { $0.level > .good }.map { "[\(["ok", "dica", "atenção", "grave"][$0.level.rawValue])] \($0.title): \($0.detail)" }
    }
}
