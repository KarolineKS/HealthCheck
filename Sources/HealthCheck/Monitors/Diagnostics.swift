import Foundation

// MARK: - Sleep: what keeps the Mac awake, and what wakes it at night

struct SleepReport: Sendable, Equatable {
    struct Blocker: Sendable, Equatable, Identifiable {
        let process: String
        let pid: Int32
        let kind: String
        let reason: String
        let duration: String
        var id: String { "\(pid)-\(kind)-\(reason)" }

        /// "20:27:22" → "20 h 27 min".
        var durationText: String {
            let minutes = TriFacts.minutes(duration)
            return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
        }

        /// Display assertions like "Powerd - Prevent sleep while display is on" are normal.
        var isNormal: Bool {
            ["powerd", "WindowServer", "bluetoothd", "sharingd", "coreaudiod", "useractivityd"].contains(process) || kind == "UserIsActive"
        }
        var explanation: String {
            if process == "caffeinate" { return "Um comando caffeinate (Terminal, script ou app) está pedindo para o Mac ficar acordado." }
            if kind.contains("Display") { return "Está impedindo a tela de apagar (comum durante vídeos e chamadas)." }
            if kind.contains("SystemSleep") { return "Está impedindo o Mac de dormir sozinho." }
            return "Mantém o Mac ativo."
        }
    }

    struct Wake: Sendable, Equatable {
        let date: Date
        let dark: Bool
        let reason: String
    }

    var blockers: [Blocker] = []
    var wakes: [Wake] = []
    /// Battery percentage lost while asleep and unplugged in the last 24 h, and for how long that was.
    /// Sleep with the charger on counts for neither.
    var sleepDrop: Int?
    var sleptHours: Double = 0

    /// The loss scaled to an 8 h night. nil when there was too little unplugged sleep to say anything.
    var dropPerNight: Double? {
        guard let sleepDrop, sleptHours >= 2 else { return nil }
        return Double(sleepDrop) / sleptHours * 8
    }

    var darkWakes24h: Int { wakes.filter(\.dark).count }
    var userWakes24h: Int { wakes.filter { !$0.dark }.count }
    var relevantBlockers: [Blocker] { blockers.filter { !$0.isNormal } }

    /// The most common reasons for waking, in plain words.
    var topReasons: [(String, Int)] {
        var counts: [String: Int] = [:]
        for wake in wakes where wake.dark { counts[Self.explain(wake.reason), default: 0] += 1 }
        return counts.sorted { $0.value > $1.value }.prefix(3).map { ($0.key, $0.value) }
    }

    static func explain(_ reason: String) -> String {
        let r = reason.lowercased()
        if r.contains("wifibt") || r.contains("wlan") || r.contains("bluetooth") { return "Wi-Fi/Bluetooth (Power Nap, iCloud, \"Despertar para acesso à rede\")" }
        if r.contains("rtc") || r.contains("maintenance") { return "Manutenção agendada do macOS" }
        if r.contains("lid") { return "Tampa aberta" }
        if r.contains("usb") || r.contains("xhc") { return "Acessório USB" }
        if r.contains("powerbutton") { return "Botão liga/desliga" }
        if r.contains("ac") && r.contains("attach") { return "Carregador conectado" }
        return "Sistema"
    }

    static func read() async -> SleepReport {
        async let assertions = Shell.run("/usr/bin/pmset", ["-g", "assertions"], timeout: 8)
        async let log = Shell.run("/usr/bin/pmset", ["-g", "log"], timeout: 15)
        var report = SleepReport()
        report.blockers = parseAssertions(await assertions.stdout).map(named)
        let parsed = parseLog(await log.stdout, since: Date().addingTimeInterval(-24 * 3600))
        report.wakes = parsed.wakes
        report.sleepDrop = parsed.drop
        report.sleptHours = parsed.hours
        return report
    }

    /// Many apps are "Electron" inside: the name people know is the one of the .app the process runs from.
    private static func named(_ blocker: Blocker) -> Blocker {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard !blocker.isNormal, proc_pidpath(blocker.pid, &buffer, UInt32(buffer.count)) > 0,
              let app = appName(inPath: String(cString: buffer)) else { return blocker }
        return Blocker(process: app, pid: blocker.pid, kind: blocker.kind, reason: blocker.reason, duration: blocker.duration)
    }

    static func appName(inPath path: String) -> String? {
        path.split(separator: "/").first { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
    }

    static func parseAssertions(_ text: String) -> [Blocker] {
        // "   pid 70863(caffeinate): [0x...] 00:01:26 PreventUserIdleSystemSleep named: "caffeinate command-line tool""
        let pattern = try! NSRegularExpression(pattern: #"pid (\d+)\(([^)]+)\): \[[^\]]+\] ([0-9:]+) (\w+) named: "([^"]*)""#)
        guard let start = text.range(of: "Listed by owning process:") else { return [] }
        let body = String(text[start.upperBound...])
        return pattern.matches(in: body, range: NSRange(body.startIndex..., in: body)).compactMap { match in
            func group(_ i: Int) -> String { Range(match.range(at: i), in: body).map { String(body[$0]) } ?? "" }
            return Blocker(process: group(2), pid: Int32(group(1)) ?? 0, kind: group(4), reason: group(5), duration: group(3))
        }
    }

    static func parseLog(_ text: String, since: Date) -> (wakes: [Wake], drop: Int?, hours: Double) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let charge = try! NSRegularExpression(pattern: #"Charge:\s?(\d+)%"#)
        var wakes: [Wake] = []
        var drop = 0, measured = false
        // Last event of the current sleep, from "Entering Sleep" until the person wakes the Mac.
        var last: (date: Date, percent: Int?, battery: Bool)?
        var hours = 0.0
        // The log has tens of thousands of lines and only a few hundred matter: look at the kind of event first,
        // in plain bytes, because reading the date is what costs.
        for line in text.utf8.split(separator: UInt8(ascii: "\n")) where line.first == UInt8(ascii: "2") {
            guard line.count > 26 else { continue }
            let event = line.dropFirst(26)
            guard ["Sleep", "DarkWake", "Wake "].contains(where: { event.starts(with: $0.utf8) }) else { continue }
            let ns = String(decoding: event, as: UTF8.self)
            let sleeps = ns.hasPrefix("Sleep") && ns.contains("Entering Sleep")
            let darkWakes = ns.hasPrefix("DarkWake") && ns.contains("DarkWake from")
            let fullWake = ns.hasPrefix("Wake ") && ns.contains("Wake from")
            guard sleeps || darkWakes || fullWake,
                  let date = formatter.date(from: String(decoding: line.prefix(25), as: UTF8.self)), date >= since else { continue }
            let percent = charge.firstMatch(in: ns, range: NSRange(ns.startIndex..., in: ns))
                .flatMap { Range($0.range(at: 1), in: ns) }.flatMap { Int(ns[$0]) }
            let battery = ns.range(of: "using batt", options: .caseInsensitive) != nil
            if let last, last.battery, battery {
                hours += max(0, date.timeIntervalSince(last.date)) / 3600
                if let before = last.percent, let percent {
                    drop += max(0, before - percent)
                    measured = true
                }
            }
            if darkWakes || fullWake { wakes.append(Wake(date: date, dark: darkWakes, reason: reasonText(ns))) }
            // A dark wake seen without its sleep (the log was cut) still belongs to a sleep.
            last = fullWake ? nil : (date, percent, battery)
        }
        return (wakes, measured ? drop : nil, hours)
    }

    private static func reasonText(_ line: String) -> String {
        guard let range = line.range(of: "due to ") else { return "" }
        return String(line[range.upperBound...].prefix(80))
    }
}

// MARK: - Startup items: launch agents and daemons, including leftovers of removed apps

struct StartupItem: Sendable, Identifiable, Hashable {
    enum Scope: String, Sendable { case user = "Só para ti", allUsers = "Todos os usuários", system = "Serviço do sistema (root)" }
    let path: String
    let label: String
    let program: String
    let scope: Scope
    let runsAtLoad: Bool
    let keepsAlive: Bool
    let problem: String?
    let running: Bool

    var id: String { path }
    var isOrphan: Bool { problem != nil }
    var vendor: String { StartupItem.vendor(for: label) }
    /// Only the user's own agents can be removed without an admin password.
    var canTrash: Bool { scope == .user }

    static func vendor(for label: String) -> String {
        let known: [(String, String)] = [
            ("com.adobe", "Adobe"), ("com.google", "Google"), ("us.zoom", "Zoom"), ("com.philandro.anydesk", "AnyDesk"),
            ("com.cloudflare", "Cloudflare WARP"), ("com.docker", "Docker"), ("com.oracle.oss.mysql", "MySQL"),
            ("ai.perplexity", "Perplexity"), ("com.epicgames", "Epic Games"), ("org.virtualbox", "VirtualBox"),
            ("homebrew.mxcl.", "Homebrew"), ("com.topazofd.warsaw", "Warsaw (segurança de banco)"),
            ("de.beyondco.herd", "Herd"), ("com.microsoft", "Microsoft"), ("com.spotify", "Spotify"),
            ("com.dropbox", "Dropbox"), ("io.tailscale", "Tailscale"), ("com.valvesoftware", "Steam"),
        ]
        if let match = known.first(where: { label.hasPrefix($0.0) }) {
            if match.1 == "Homebrew" { return "Homebrew · " + label.replacingOccurrences(of: "homebrew.mxcl.", with: "") }
            return match.1
        }
        let parts = label.split(separator: ".")
        return parts.count > 1 ? String(parts[1]).capitalized : label
    }

    static func scan() async -> [StartupItem] {
        let running = await Shell.run("/bin/launchctl", ["list"], timeout: 6).stdout
        let active = Set(running.split(separator: "\n").compactMap { line -> String? in
            let cols = line.split(separator: "\t")
            return cols.count == 3 && cols[0] != "-" ? String(cols[2]) : nil
        })
        let home = NSHomeDirectory()
        let folders: [(String, Scope)] = [
            (home + "/Library/LaunchAgents", .user), ("/Library/LaunchAgents", .allUsers), ("/Library/LaunchDaemons", .system),
        ]
        var items: [StartupItem] = []
        let fm = FileManager.default
        for (folder, scope) in folders {
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".plist") {
                let path = folder + "/" + name
                let plist = (try? Data(contentsOf: URL(fileURLWithPath: path)))
                    .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
                items.append(item(path: path, plist: plist, scope: scope, active: active))
            }
        }
        return items.sorted { ($0.isOrphan ? 0 : 1, $0.vendor) < ($1.isOrphan ? 0 : 1, $1.vendor) }
    }

    private static func item(path: String, plist: [String: Any]?, scope: Scope, active: Set<String>) -> StartupItem {
        let fileLabel = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        guard let plist, !plist.isEmpty else {
            return StartupItem(path: path, label: fileLabel, program: "", scope: scope, runsAtLoad: false, keepsAlive: false,
                               problem: plist == nil ? "Arquivo ilegível" : "Arquivo vazio: sobra de um app que já foi atualizado ou removido",
                               running: false)
        }
        let label = plist["Label"] as? String ?? fileLabel
        let args = plist["ProgramArguments"] as? [String] ?? []
        var program = plist["Program"] as? String ?? args.first ?? ""
        // `open /Applications/X.app` style: the real target is the app.
        if (program == "open" || program == "/usr/bin/open"), let app = args.first(where: { $0.hasSuffix(".app") }) { program = app }
        if program.hasPrefix("~") { program = NSHomeDirectory() + program.dropFirst() }
        var problem: String?
        if plist["BundleProgram"] == nil, program.hasPrefix("/"), !FileManager.default.fileExists(atPath: program) {
            problem = "O programa não existe mais: o app foi removido e deixou isto para trás"
        }
        return StartupItem(path: path, label: label, program: program, scope: scope,
                           runsAtLoad: plist["RunAtLoad"] as? Bool ?? false, keepsAlive: plist["KeepAlive"] != nil,
                           problem: problem, running: active.contains(label))
    }
}

// MARK: - Where "System Data" and other hidden space goes

struct SpaceHog: Sendable, Identifiable, Hashable {
    let name: String
    let path: String
    let size: Int64
    let what: String
    let advice: String
    let safety: Safety
    let pane: String?
    var id: String { path }

    struct Spec: Sendable {
        let name, path, what, advice: String
        let safety: Safety
        let pane: String?
    }

    static let specs: [Spec] = {
        let h = NSHomeDirectory()
        return [
            Spec(name: "Disco virtual do Docker", path: h + "/Library/Containers/com.docker.docker",
                 what: "Imagens, containers, volumes e cache de build ficam num arquivo único que só cresce.",
                 advice: "Limpe na tela Docker; depois o arquivo encolhe sozinho.", safety: .review, pane: "docker"),
            Spec(name: "Backups de iPhone/iPad", path: h + "/Library/Application Support/MobileSync/Backup",
                 what: "Cópias locais feitas pelo Finder. Aparecem como “Dados do Sistema”.",
                 advice: "Finder → teu iPhone → Gerenciar Backups. Apague os de aparelhos que não usas mais.", safety: .review, pane: nil),
            Spec(name: "Xcode · DerivedData", path: h + "/Library/Developer/Xcode/DerivedData",
                 what: "Builds intermediários. O Xcode recria quando precisar.", advice: "Seguro apagar com o Xcode fechado.", safety: .safe, pane: "cleanup"),
            Spec(name: "Xcode · iOS DeviceSupport", path: h + "/Library/Developer/Xcode/iOS DeviceSupport",
                 what: "Símbolos de cada versão de iOS que já conectaste.", advice: "Pode apagar as versões antigas.", safety: .safe, pane: "cleanup"),
            Spec(name: "Simuladores", path: h + "/Library/Developer/CoreSimulator",
                 what: "Aparelhos e runtimes do Simulador.", advice: "No Terminal: xcrun simctl delete unavailable.", safety: .review, pane: nil),
            Spec(name: "Xcode · Archives", path: h + "/Library/Developer/Xcode/Archives",
                 what: "Versões publicadas de apps.", advice: "Guarda as que ainda precisas para depurar.", safety: .caution, pane: nil),
            Spec(name: "Caches de apps", path: h + "/Library/Caches",
                 what: "Arquivos temporários que os apps recriam.", advice: "A tela Limpeza mostra os maiores.", safety: .safe, pane: "cleanup"),
            Spec(name: "Logs", path: h + "/Library/Logs", what: "Registros de apps.", advice: "Seguro limpar os antigos.", safety: .safe, pane: "cleanup"),
            Spec(name: "Cache do npm", path: h + "/.npm", what: "Pacotes baixados pelo npm.", advice: "Recriado quando preciso.", safety: .safe, pane: "cleanup"),
            Spec(name: "Store do pnpm", path: h + "/Library/pnpm", what: "Pacotes do pnpm.", advice: "pnpm store prune.", safety: .safe, pane: nil),
            Spec(name: "Gradle", path: h + "/.gradle", what: "Cache de builds Android/Java.", advice: "Recriado quando preciso.", safety: .safe, pane: nil),
            Spec(name: "Modelos de IA (Hugging Face)", path: h + "/.cache/huggingface", what: "Modelos baixados por ferramentas de IA.", advice: "Apague os que não usas.", safety: .review, pane: nil),
            Spec(name: "Ollama", path: h + "/.ollama", what: "Modelos de IA locais.", advice: "ollama rm <modelo> para os que não usas.", safety: .review, pane: nil),
            Spec(name: "Downloads", path: h + "/Downloads", what: "Tudo que baixaste.", advice: "A Limpeza lista os de mais de 60 dias.", safety: .review, pane: "cleanup"),
            Spec(name: "Lixeira", path: h + "/.Trash", what: "Ainda ocupa espaço até esvaziar.", advice: "Esvazie na tela Limpeza.", safety: .safe, pane: "cleanup"),
        ]
    }()

    /// Everything measured in one pass, with the places that exist but didn't answer.
    struct Measurement: Sendable {
        var sizes: [String: Int64] = [:]
        var unread: [String] = []
    }

    /// Below this, a folder is not worth a line on screen.
    static let minimum: Int64 = 400_000_000
    private static let appSupport = NSHomeDirectory() + "/Library/Application Support"

    static func scan() async -> [SpaceHog] { hogs(in: await measure()) }

    static func hogs(in measurement: Measurement) -> [SpaceHog] {
        let bySpec = Dictionary(uniqueKeysWithValues: specs.map { ($0.path, $0) })
        return measurement.sizes.compactMap { path, size -> SpaceHog? in
            if let spec = bySpec[path] {
                guard size >= minimum else { return nil }
                return SpaceHog(name: spec.name, path: path, size: size, what: spec.what, advice: spec.advice, safety: spec.safety, pane: spec.pane)
            }
            guard size >= 1_000_000_000 else { return nil }
            return SpaceHog(name: name(for: path), path: path, size: size,
                            what: "Bancos de dados, modelos e caches que o app guarda.",
                            advice: "Veja nos ajustes do app se dá para limpar; não apague a pasta inteira com o app instalado.",
                            safety: .caution, pane: nil)
        }.sorted { $0.size > $1.size }
    }

    static func name(for path: String) -> String {
        specs.first { $0.path == path }?.name ?? "Dados do app \((path as NSString).lastPathComponent)"
    }

    /// Measures every known spot, a few at a time (each `du` holds threads while it waits).
    static func measure() async -> Measurement {
        let present = specs.map(\.path).filter { FileManager.default.fileExists(atPath: $0) }
        var result = Measurement()
        for start in stride(from: 0, to: present.count, by: 5) {
            await withTaskGroup(of: (String, Int64?).self) { group in
                for path in present[start..<min(start + 5, present.count)] { group.addTask { (path, await du(path)) } }
                for await (path, size) in group { if let size { result.sizes[path] = size } else { result.unread.append(path) } }
            }
        }
        if let apps = await appSupportSizes() {
            result.sizes.merge(apps) { own, _ in own }
        } else {
            result.unread.append(appSupport)
        }
        return result
    }

    /// Folders inside Application Support (apps keep models, caches and databases there), in one `du` pass.
    /// nil when it didn't finish: half a measurement would look like space that vanished.
    private static func appSupportSizes(minimum: Int64 = 50_000_000) async -> [String: Int64]? {
        let result = await Shell.run("/usr/bin/du", ["-k", "-d", "1", appSupport], timeout: 40)
        guard !result.timedOut, !result.stdout.isEmpty else { return nil }
        var sizes: [String: Int64] = [:]
        for line in result.stdout.split(separator: "\n") {
            let cols = line.split(separator: "\t", maxSplits: 1)
            guard cols.count == 2, let kb = Int64(cols[0]) else { continue }
            let path = String(cols[1])
            guard path != appSupport, (path as NSString).lastPathComponent != "MobileSync", kb * 1024 >= minimum else { continue }
            sizes[path] = kb * 1024
        }
        return sizes
    }

    static func du(_ path: String) async -> Int64? {
        let result = await Shell.run("/usr/bin/du", ["-sk", path], timeout: 20)
        guard !result.timedOut else { return nil }
        return result.stdout.split(separator: "\t").first.flatMap { Int64($0) }.map { $0 * 1024 }
    }

    /// Local Time Machine snapshots count as "System Data" and macOS removes them when it needs space.
    static func localSnapshots() async -> Int {
        let out = await Shell.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"], timeout: 8).stdout
        return out.split(separator: "\n").filter { $0.contains("com.apple.TimeMachine") }.count
    }
}

// MARK: - What is this process?

enum ProcessGlossary {
    struct Entry: Sendable {
        let what: String
        let tip: String
    }

    static func isKnown(_ name: String) -> Bool { table[name.lowercased()] != nil }

    static func explain(_ name: String) -> Entry? {
        let key = name.lowercased()
        if let exact = table[key] { return exact }
        if key.contains("helper") && key.contains("chrome") { return table["google chrome helper"] }
        if key.hasPrefix("com.docker") || key == "docker" { return table["com.docker.backend"] }
        if key.contains("helper (renderer)") || key.contains("helper (gpu)") {
            return Entry(what: "Parte de um app feito com Electron/Chromium (abas, janelas, extensões).",
                         tip: "O consumo é do app principal: feche janelas ou abas pesadas dele.")
        }
        return nil
    }

    private static let table: [String: Entry] = [
        "kernel_task": Entry(what: "O núcleo do macOS. Quando o Mac esquenta, ele “segura” a CPU de propósito para resfriar.",
                             tip: "CPU alta aqui costuma ser calor: tire do colo, feche apps pesados, verifique carregador e hubs."),
        "windowserver": Entry(what: "Desenha tudo que aparece na tela.",
                              tip: "Sobe com monitores externos, muitas janelas e efeitos. Feche janelas e, se pesar, ligue “Reduzir transparência” em Acessibilidade → Tela."),
        "mds_stores": Entry(what: "Indexação do Spotlight (busca do Mac).",
                            tip: "Normal depois de atualizar ou copiar muitos arquivos. Deixe o Mac ligado na tomada para terminar."),
        "mds": Entry(what: "Gerencia o índice do Spotlight.", tip: "Normal em picos; some quando a indexação termina."),
        "mdworker_shared": Entry(what: "Lê arquivos para o Spotlight.", tip: "Normal em picos depois de muitos arquivos novos."),
        "corespotlightd": Entry(what: "Indexa conteúdo de apps para o Spotlight.", tip: "Se ficar alto por horas, reinicie o Mac."),
        "photoanalysisd": Entry(what: "O app Fotos analisando rostos e objetos.", tip: "Roda mais com o Mac ocioso e na tomada; termina sozinho."),
        "mediaanalysisd": Entry(what: "Análise de fotos e vídeos (Texto ao vivo, busca visual).", tip: "Temporário; termina sozinho."),
        "bird": Entry(what: "Sincronização do iCloud Drive.", tip: "Alto enquanto envia/baixa arquivos. Pausar no Finder resolve na hora."),
        "cloudd": Entry(what: "Sincronização do iCloud.", tip: "Alto durante uploads grandes (Fotos, Mesa e Documentos)."),
        "fileproviderd": Entry(what: "Ponte entre o Finder e serviços de nuvem (iCloud, Google Drive, Dropbox).", tip: "Sobe durante sincronização."),
        "backupd": Entry(what: "Backup do Time Machine.", tip: "Normal durante o backup."),
        "softwareupdated": Entry(what: "Atualizações do macOS.", tip: "Normal enquanto baixa ou prepara atualização."),
        "syspolicyd": Entry(what: "Verifica a segurança de apps abertos (Gatekeeper).", tip: "Pico rápido ao abrir apps novos."),
        "xprotectservice": Entry(what: "Antivírus embutido do macOS.", tip: "Normal em picos curtos."),
        "trustd": Entry(what: "Confere certificados de segurança.", tip: "Normal."),
        "launchd": Entry(what: "Inicia todos os outros processos.", tip: "Não encerre."),
        "coreaudiod": Entry(what: "Áudio do Mac.", tip: "Se o som travar, ele pode ser reiniciado."),
        "bluetoothd": Entry(what: "Bluetooth.", tip: "Normal."),
        "airportd": Entry(what: "Wi-Fi.", tip: "Normal."),
        "powerd": Entry(what: "Gerencia energia e sono.", tip: "Normal."),
        "logd": Entry(what: "Registros do sistema.", tip: "Alto se algum app está escrevendo log demais."),
        "spotlight": Entry(what: "Busca do Spotlight.", tip: "Normal."),
        "google chrome helper": Entry(what: "Abas, extensões e GPU do Chrome. Cada aba vira um desses.",
                                      tip: "Feche abas pesadas ou use Chrome → Mais ferramentas → Gerenciador de tarefas."),
        "com.docker.backend": Entry(what: "O motor do Docker Desktop (máquina virtual Linux).",
                                    tip: "Reserva memória mesmo parado. Feche o Docker quando não estiver usando."),
        "com.docker.virtualization": Entry(what: "A máquina virtual do Docker.", tip: "Ajuste a memória em Docker → Settings → Resources."),
        "virtualization.virtualmachine": Entry(what: "Uma máquina virtual (Docker, UTM, Parallels).", tip: "Reserva a RAM configurada."),
        "node": Entry(what: "Um programa em Node.js (servidor de desenvolvimento, build, ferramenta).", tip: "Veja na tela Rede qual porta ele usa."),
        "python3": Entry(what: "Um script ou ferramenta em Python.", tip: "Pode ser um servidor, uma automação ou um modelo de IA local."),
        "claude": Entry(what: "Claude Code ou o app Claude.", tip: "Normal enquanto está trabalhando."),
    ]
}
