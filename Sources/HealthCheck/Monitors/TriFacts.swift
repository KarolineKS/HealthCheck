import Foundation

/// Builds the snapshot of real readings that goes to Doc's model with each question.
/// Everything here is measured now; the model is told to use only these numbers.
@MainActor
enum TriFacts {
    static func collect(question: String, system: SystemMonitor, processes: ProcessStore, ports: PortStore,
                        docker: DockerStore, cleanup: CleanupStore) async -> [String: Any] {
        let q = question.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
        func mentions(_ words: [String]) -> Bool { words.contains { q.contains($0) } }
        let topics = DocTopic.detect(question)

        var facts: [String: Any] = [:]
        let machine = system.machine
        facts["mac"] = "\(machine.productName), \(machine.chip), \(Fmt.memory(machine.memory)) de RAM, \(machine.osVersion), ligado há \(Fmt.duration(since: machine.bootDate))"
        facts["cpu"] = ["uso_total": Fmt.percent(system.cpu.total), "carga_1min": Fmt.number(system.cpu.load1, decimals: 1),
                        "nucleos": machine.totalCores]
        let memory = system.memory
        facts["memoria"] = ["em_uso": Fmt.memory(memory.used), "total": Fmt.memory(memory.total), "pressao": memory.pressure.label,
                            "swap_usado": Fmt.memory(memory.swapUsed), "cache_devolvivel": Fmt.memory(memory.cached)]
        let disk = system.disk
        facts["disco"] = ["livre": Fmt.disk(disk.free), "total": Fmt.disk(disk.total), "usado": Fmt.percent(disk.usedPercent),
                          "disponivel_segundo_finder": Fmt.disk(disk.available)]
        facts["temperatura"] = temperature(system)
        if let battery = system.battery {
            var info: [String: Any] = ["fonte": battery.source.label]
            if let charge = battery.charge { info["carga"] = Fmt.percent(charge) }
            if let health = battery.health { info["condicao"] = health }
            if let capacity = battery.maximumCapacityPercent { info["capacidade_maxima"] = "\(capacity)%" }
            if let cycles = battery.cycleCount { info["ciclos"] = cycles }
            if let minutes = battery.minutes { info[battery.isCharging == true ? "minutos_ate_carregar_tudo" : "minutos_de_uso_restantes"] = minutes }
            facts["bateria"] = info
        }
        if system.gpu.available { facts["gpu"] = ["uso": Fmt.percent(system.gpu.utilization), "memoria": Fmt.memory(system.gpu.memoryUsed)] }

        let mine = processes.processes.filter { $0.memory > 0 }
        facts["apps_mais_memoria"] = Array(mine.sorted { $0.memory > $1.memory }.prefix(6)).map { "\($0.name): \(Fmt.memory($0.memory))" }
        facts["apps_mais_cpu"] = Array(processes.processes.sorted { $0.cpu > $1.cpu }.prefix(5)).filter { $0.cpu >= 1 }
            .map { process in
                var text = "\(process.name): \(Fmt.percent(process.cpu, decimals: 1)) de um núcleo"
                if process.sustainedCPU { text += " (alto há mais de 10 s)" }
                if let info = ProcessGlossary.explain(process.name) { text += " — \(info.what)" }
                return text
            }
        if let named = processes.processes.first(where: { q.contains($0.name.lowercased()) && $0.name.count > 3 }),
           let info = ProcessGlossary.explain(named.name) {
            facts["processo_perguntado"] = "\(named.name): \(Fmt.percent(named.cpu)) CPU, \(Fmt.memory(named.memory)). O que é: \(info.what) Dica: \(info.tip)"
        } else if let word = q.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).map(String.init)
            .first(where: { $0.count > 3 && ProcessGlossary.isKnown($0) }), let info = ProcessGlossary.explain(word) {
            facts["processo_perguntado"] = "\(word): sem leitura de CPU ou memória agora. O que é: \(info.what) Dica: \(info.tip)"
        }

        let checkup = CheckupStore.shared
        if checkup.lastRun != nil {
            facts["checkup"] = ["nota": "\(checkup.score)/100", "problemas": checkup.summaryForTri.isEmpty ? ["nenhum"] : checkup.summaryForTri]
        }

        if !topics.isDisjoint(with: [.sleep, .battery]) || mentions(["bateria", "sono", "dorm", "noite", "descarreg", "acord", "tampa", "energia", "caffeinate", "wake"]) {
            let sleep = checkup.sleep != nil ? checkup.sleep! : await SleepReport.read()
            var info: [String: Any] = ["acordou_sozinho_24h": "\(sleep.darkWakes24h) vezes", "acordou_pela_pessoa_24h": sleep.userWakes24h]
            if let drop = sleep.sleepDrop { info["bateria_perdida_dormindo"] = "\(drop)% em \(Fmt.number(sleep.sleptHours, decimals: 1)) h de sono fora da tomada" }
            if !sleep.topReasons.isEmpty { info["motivos_de_acordar"] = sleep.topReasons.map { "\($0.0): \($0.1)×" } }
            info["impedindo_sono_agora"] = sleep.relevantBlockers.isEmpty ? ["nada fora do normal"]
                : sleep.relevantBlockers.map { "\($0.process) (há \($0.durationText)): \($0.explanation)" }
            facts["sono_24h"] = info
        }

        if topics.contains(.startup) || mentions(["inicia", "inicio", "login", "segundo plano", "abre sozinho", "abrem sozinh", "launch", "agente", "background", "sobra"]) {
            let items = checkup.startup.isEmpty ? await StartupItem.scan() : checkup.startup
            facts["itens_de_inicio"] = [
                "total": items.count,
                "sobras_de_apps_removidos": items.filter(\.isOrphan).map { "\($0.vendor) · \($0.label)" },
                "por_fabricante": Dictionary(grouping: items.filter { !$0.isOrphan }, by: \.vendor).map { "\($0.key): \($0.value.count)" }.sorted(),
            ]
        }

        if topics.contains(.network) || mentions(["porta", "rede", "localhost", "servidor", "conex", "internet", "wifi"]) {
            facts["portas_abertas"] = ports.listening.prefix(15).map { entry in
                "\(entry.port) · \(entry.command)" + (entry.projectName.map { " · projeto \($0)" } ?? "") + " · \(entry.exposure.label)"
            }
        }

        if !topics.isDisjoint(with: [.docker, .disk]) || mentions(["docker", "container", "espaco", "esaco", "espco", "disco", "armazen", "liberar", "otimiz", "limp", "cheio", "gb"]) {
            var info: [String: Any] = [:]
            switch docker.status {
            case .running(let version): info["estado"] = "rodando (versão \(version))"
            case .notResponding: info["estado"] = "aberto mas não responde"
            case .notInstalled: info["estado"] = "não instalado"
            default: info["estado"] = "não verificado ainda"
            }
            if let size = docker.diskImageSize { info["disco_virtual_no_mac"] = Fmt.disk(size) }
            if docker.totalSize > 0 { info["usado_por_imagens_containers_volumes"] = Fmt.disk(docker.totalSize) }
            if docker.totalReclaimable > 0 { info["recuperavel_com_limpeza"] = Fmt.disk(docker.totalReclaimable) }
            facts["docker"] = info
        }

        if topics.contains(.disk) || mentions(["espaco", "esaco", "espco", "espaso", "disco", "armazen", "liberar", "otimiz", "limp", "cheio", "pesad", "ocupa", "gb", "lixeira"]) {
            let hogs = checkup.hogs.isEmpty ? await SpaceHog.scan() : checkup.hogs
            if let change = SpaceHistory.shared.change(.day) { facts["o_que_mudou_no_disco"] = change.lines }
            facts["onde_esta_o_espaco"] = hogs.prefix(10).map { "\($0.name): \(Fmt.disk($0.size)) (\(Fmt.shortPath($0.path)))" }
            if checkup.snapshots > 0 { facts["snapshots_time_machine"] = "\(checkup.snapshots) (o macOS apaga sozinho)" }
            if cleanup.trashSize == nil { await cleanup.refreshTrashSize() }
            facts["lixeira"] = cleanup.trashSize.map { Fmt.disk($0) } ?? "tamanho não lido (falta o Acesso Total ao Disco); dá para esvaziar na tela Limpeza"
            if cleanup.lastScan != nil {
                facts["tela_limpeza_encontrou"] = cleanup.categories.map { "\($0.title): \(Fmt.disk($0.total))" }
            } else {
                facts["tela_limpeza"] = "ainda não analisada; a tela Limpeza mostra caches, logs, node_modules parados e downloads antigos"
            }
        }

        if topics.contains(.prints) || mentions(["print", "captura", "screenshot", "tela que tirei"]) {
            let recent = await Task.detached(priority: .utility) { TriRecentScreenshots.scan() }.value
            facts["pasta_dos_prints"] = "Imagens → Capturas de Tela (os novos ficam no topo; os com mais de 7 dias vão para Arquivo/ANO/MÊS)"
            facts["prints_ultimas_24h"] = recent.captures.map { "\($0.name) · \($0.folder)" }
            let found = await PrintSearch.search(question)
            if !found.isEmpty { facts["busca_de_prints_encontrou"] = found }
        }
        let totals = appTotals(processes)
        facts["ram_por_app"] = totals.memory
        if !totals.cpu.isEmpty { facts["cpu_por_app"] = totals.cpu }
        facts["tendencias"] = trends(system)
        let alerts = TriWatcher.shared.recent.filter { Date().timeIntervalSince($0.date) < 12 * 3600 }
        if !alerts.isEmpty {
            facts["avisos_que_o_tri_mandou"] = alerts.map { "\($0.date.formatted(date: .omitted, time: .shortened)): \($0.title) — \($0.body)" }
        }
        facts["conclusoes_do_healthcheck"] = prioritized(conclusions(system: system, processes: processes, docker: docker, sleep: checkup.sleep,
                                                   startup: checkup.startup))
        return facts
    }

    /// Most serious first, so the model starts its answer with what matters most.
    nonisolated static func prioritized(_ items: [String]) -> [String] {
        func rank(_ text: String) -> Int {
            let t = text.uppercased()
            // "Normal sob carga; só é problema se…" is good news, whatever words come later.
            if [": OK (", ": OK. ", "NORMAL", "NENHUM PROCESSO"].contains(where: t.contains) { return 2 }
            if ["GRAVE", "PROBLEMA", "QUASE CHEIO", "TRAVADO", "DESGASTADA"].contains(where: t.contains) { return 0 }
            if ["APERTADA", "ATENÇÃO", "QUENTE", "PESADO", "FALTA DE RAM", "OCUPA"].contains(where: t.contains) { return 1 }
            return 2
        }
        return items.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .enumerated().map { "\($0.offset + 1). \($0.element.element)" }
    }

    /// Judgments made in code, so the small model doesn't have to reason about thresholds (where it gets things wrong).
    static func conclusions(system: SystemMonitor, processes: ProcessStore, docker: DockerStore,
                            sleep: SleepReport?, startup: [StartupItem]) -> [String] {
        var out: [String] = []
        let memory = system.memory
        let heavyText = ProcessStore.heaviestApp(processes.processes)
            .map { " Maior consumidor que dá para fechar: \($0.name) (\(Fmt.memory($0.bytes)), somando todas as partes)." } ?? ""
        switch memory.pressure {
        case .critical: out.append("MEMÓRIA: GRAVE. A RAM não dá conta; o Mac fica lento por isso.\(heavyText)")
        case .warning: out.append("MEMÓRIA: APERTADA. Fechar um app pesado alivia.\(heavyText)")
        case .normal where AttentionRules.swapIsHeavy(used: memory.swapUsed, total: memory.total):
            out.append("MEMÓRIA: APERTADA. O macOS não deu alerta agora, mas \(Fmt.memory(memory.swapUsed)) estão no disco por falta de RAM (swap), e isso pode deixar o Mac lento. Fechar um app pesado alivia.\(heavyText)")
        case .normal where memory.swapUsed > 2_000_000_000:
            out.append("MEMÓRIA: OK AGORA, mas houve falta de RAM antes (\(Fmt.memory(memory.swapUsed)) de swap, que diminui aos poucos).\(heavyText)")
        default: out.append("MEMÓRIA: OK. Não é a causa de lentidão.")
        }
        let disk = system.disk
        if disk.total > 0 {
            switch AttentionRules.diskLevel(capacity: disk.total, free: disk.free) {
            case .critical: out.append("DISCO: QUASE CHEIO (\(Fmt.disk(disk.free)) livres). O macOS pode ficar lento e não atualizar. É prioridade.")
            case .low: out.append("DISCO: ATENÇÃO, pouco espaço (\(Fmt.disk(disk.free)) livres).")
            case .normal: out.append("DISCO: OK (\(Fmt.disk(disk.free)) livres).")
            }
        }
        if let change = SpaceHistory.shared.change(.day), abs(change.freeDelta) >= 1_000_000_000 {
            let top = change.items.first { ($0.delta > 0) == (change.freeDelta < 0) }
            out.append("MUDANÇA: \(change.headline) desde \(SpaceChange.moment(change.since))." + (top.map { " Quem mais \($0.delta > 0 ? "cresceu" : "diminuiu"): \($0.name) (\(SpaceChange.signed($0.delta)))." } ?? ""))
        }
        let cpuHogs = processes.processes.filter { $0.sustainedCPU && $0.cpu > 50 }.sorted { $0.cpu > $1.cpu }
        if let hog = cpuHogs.first {
            out.append("CPU: \(hog.name) está pesado há um tempo (\(Fmt.percent(hog.cpu)) de um núcleo). É a causa provável de calor/lentidão/bateria.")
        } else {
            out.append("CPU: nenhum processo pesado de forma contínua.")
        }
        let reading = system.cpuTemperature
        let chip = [reading?.performance?.maximum, reading?.efficiency?.maximum, reading?.gpu?.maximum].compactMap { $0 }.max()
        let fans = reading?.fans ?? []
        switch system.thermal {
        case .serious, .critical: out.append("CALOR: PROBLEMA. O macOS está reduzindo a velocidade para resfriar" + (chip.map { String(format: " (chip a %.0f °C)", $0) } ?? "") + ".")
        default:
            if let chip {
                out.append(heatText(chip: chip, hasFans: !fans.isEmpty, fansIdle: fans.allSatisfy(\.isIdle)))
            } else {
                out.append(system.thermal == .fair ? "CALOR: moderado (nível do macOS), comum sob carga." : "CALOR: normal.")
            }
        }
        if let battery = reading?.battery?.maximum, battery >= 38 {
            out.append(String(format: "BATERIA QUENTE: %.0f °C. Calor é o que mais envelhece bateria; tirar de cima de tecido e evitar carregar quente.", battery))
        }
        if let sleep {
            if let drop = sleep.sleepDrop, let perNight = sleep.dropPerNight {
                out.append(perNight <= 5
                           ? "SONO: NORMAL. Perdeu \(drop)% dormindo em \(Int(sleep.sleptHours)) h (até 5% por noite é esperado). Os \(sleep.darkWakes24h) despertares rápidos não estão gastando bateria de forma relevante."
                           : "SONO: PROBLEMA. Perdeu \(drop)% dormindo em \(Int(sleep.sleptHours)) h (mais de 5% por noite). Causa provável: \(sleep.topReasons.first?.0 ?? "despertares de rede").")
            }
            if let blocker = sleep.relevantBlockers.first(where: { Self.minutes($0.duration) >= 30 }) {
                out.append("SONO: \(blocker.process) impede o sono há \(blocker.durationText).")
            }
        }
        if case .notResponding = docker.status { out.append("DOCKER: aberto mas travado. Reiniciar resolve.") }
        if let size = docker.diskImageSize, size > 20_000_000_000 {
            out.append("DOCKER: ocupa \(Fmt.disk(size)) de ESPAÇO NO DISCO (não é RAM). " + (docker.safeReclaimable >= 100_000_000
                       ? "A Limpeza segura da tela Docker libera ~\(Fmt.disk(docker.safeReclaimable)) sem risco."
                       : "A Limpeza segura da tela Docker não tem nada para liberar agora."))
        }
        let orphans = startup.filter(\.isOrphan).count
        if orphans > 0 { out.append("INÍCIO: \(orphans) sobra(s) de apps removidos; podem ir para a Lixeira na tela Itens de início.") }
        if let battery = system.battery, let capacity = battery.maximumCapacityPercent {
            out.append(capacity >= 80 ? "BATERIA: saúde boa (\(capacity)% da capacidade original)." : "BATERIA: desgastada (\(capacity)%); abaixo de 80% a Apple recomenda serviço.")
        }
        return out
    }

    nonisolated static func heatText(chip: Double, hasFans: Bool, fansIdle: Bool) -> String {
        let degrees = String(format: "%.0f °C", chip)
        switch chip {
        case 95...: return "CALOR: chip a \(degrees), trabalhando pesado. Normal sob carga; só é problema se ficar assim com o Mac parado."
        case 80..<95: return "CALOR: NORMAL SOB CARGA. Chip a \(degrees), dentro do limite dele."
        default: return "CALOR: NORMAL. Chip a \(degrees)" + (hasFans && fansIdle ? ", ventoinhas paradas ou no mínimo." : ".")
        }
    }

    /// "01:23:45" or "00:31" → minutes.
    nonisolated static func minutes(_ duration: String) -> Int {
        let parts = duration.split(separator: ":").compactMap { Int($0) }
        switch parts.count {
        case 3: return parts[0] * 60 + parts[1]
        case 2: return parts[0]
        default: return 0
        }
    }

    /// Human-readable version of the readings, for the "what I read" disclosure.
    static func lines(_ facts: [String: Any], indent: String = "") -> [String] {
        facts.keys.sorted().flatMap { key -> [String] in
            let label = key.replacingOccurrences(of: "_", with: " ")
            switch facts[key] {
            case let dict as [String: Any]: return ["\(indent)\(label):"] + lines(dict, indent: indent + "  ")
            case let list as [Any]: return ["\(indent)\(label):"] + list.map { "\(indent)  • \($0)" }
            case let value?: return ["\(indent)\(label): \(value)"]
            default: return []
            }
        }
    }

    private static func temperature(_ system: SystemMonitor) -> [String: Any] {
        var info: [String: Any] = ["nivel_termico_macos": system.thermal.label]
        if let r = system.cpuTemperature,
           ProcessInfo.processInfo.systemUptime - r.sampledAt <= CPUTemperatureReader.staleAfter {
            let parts: [(String, CPUTemperatureReading.Group?, String)] = [
                ("cpu_desempenho", r.performance, "normal até ~100 °C sob carga"),
                ("cpu_eficiencia", r.efficiency, "normal até ~100 °C sob carga"),
                ("gpu", r.gpu, "normal até ~100 °C sob carga"),
                ("ssd", r.ssd, "confortável até 55 °C, acima de 70 °C perde velocidade"),
                ("bateria", r.battery, "confortável até 35 °C, acima de 40 °C desgasta"),
                ("apoio_das_maos", r.palmRest, "conforto; acima de 42 °C incomoda"),
                ("ar_interno", r.airflow, "acima de 65 °C indica ventilação tapada"),
            ]
            for (key, group, ref) in parts { if let g = group { info[key] = String(format: "%.0f °C (%@)", g.maximum, ref) } }
            if !r.fans.isEmpty {
                info["ventoinhas"] = r.fans.map { $0.rpm < 1 ? "parada (normal quando o chip não precisa dela)" : $0.isIdle ? "no mínimo (\(Int($0.rpm)) rpm), sem esforço" : "\(Int($0.rpm)) rpm, \(Int($0.effort * 100))% da força" }
            }
        }
        return info
    }

    /// What changed over the last hours, from the per-minute history.
    static func trends(_ system: SystemMonitor) -> [String] { trends(system.minutes.filter { $0.date >= system.machine.bootDate }) }

    nonisolated static func trends(_ minutes: [MinutePoint], now: Date = Date()) -> [String] {
        let br = Locale(identifier: "pt_BR")
        func f(_ format: String, _ value: Double) -> String { String(format: format, locale: br, value) }
        var out: [String] = []
        var previousCount = 0
        for hours in [1, 6] {
            let since = now.addingTimeInterval(-Double(hours) * 3600)
            let points = minutes.filter { $0.date >= since }
            // Skip a longer window that holds nothing beyond the shorter one.
            guard points.count >= 10, points.count > previousCount + 5 else { continue }
            previousCount = points.count
            let cpuAvg = points.map(\.cpu).reduce(0, +) / Double(points.count)
            let busy = points.filter { $0.cpu > 70 }.count
            var line = hours == 1 ? "Última hora: CPU média \(Int(cpuAvg))%" : "Últimas \(hours) h: CPU média \(Int(cpuAvg))%"
            if busy > 0 { line += ", \(busy) min acima de 70%" }
            let temps = points.compactMap(\.temperature)
            if let peak = temps.max() { line += f(", pico de temperatura %.0f °C", peak) }
            let hot = temps.filter { $0 >= 95 }.count
            if hot > 0 { line += ", \(hot) min acima de 95 °C" }
            if let first = points.first, let last = points.last {
                let swap = last.swapGB - first.swapGB
                if abs(swap) >= 0.5 { line += ", swap " + (swap > 0 ? "+" : "") + f("%.1f GB", swap) }
                let disk = last.diskFreeGB - first.diskFreeGB
                if abs(disk) >= 1 { line += ", espaço livre " + (disk > 0 ? "+" : "") + f("%.0f GB", disk) }
            }
            out.append(line + ".")
        }
        return out.isEmpty ? ["Histórico ainda curto (o HealthCheck guarda um ponto por minuto enquanto aberto)."] : out
    }

    /// Per-app totals (helpers summed), which is what people mean by "o Chrome".
    static func appTotals(_ processes: ProcessStore) -> (memory: [String], cpu: [String]) {
        let groups: [String: [ProcInfo]] = Dictionary(grouping: processes.processes.filter { $0.pid != getpid() }) { MemoryExplainer.appName($0) }
        let rows: [(String, Int64, Double, Int)] = groups.map { name, list in
            (name, list.reduce(Int64(0)) { $0 + $1.memory }, list.reduce(0.0) { $0 + $1.cpu }, list.count)
        }
        let memory = rows.sorted { $0.1 > $1.1 }.prefix(6).map { "\($0.0): \(Fmt.memory($0.1)) de RAM (\($0.3) processo(s))" }
        let cpu = rows.filter { $0.2 >= 5 }.sorted { $0.2 > $1.2 }.prefix(5).map { "\($0.0): \(Int($0.2))% de CPU" }
        return (memory, cpu)
    }
}

/// Asks the Busca de Prints app (if installed) which prints match the question.
enum PrintSearch {
    static func search(_ question: String) async -> [String] {
        let candidates = [
            NSHomeDirectory() + "/Developer/BuscaDePrints/build/Busca de Prints.app/Contents/MacOS/BuscaDePrints",
            "/Applications/Busca de Prints.app/Contents/MacOS/BuscaDePrints",
        ]
        guard let tool = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return [] }
        let result = await Shell.run(tool, ["--buscar-json", question], timeout: 15)
        guard result.ok, let data = result.stdout.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.prefix(5).map { item in
            let date = item["data"] as? String ?? ""
            let what = item["descricao"] as? String ?? ""
            let file = item["arquivo"] as? String ?? ""
            return "\(date) · \(what) · \(file)"
        }
    }
}
