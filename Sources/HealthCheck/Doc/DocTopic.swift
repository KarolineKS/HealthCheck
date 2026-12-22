import Foundation

/// What a question is about. Decided by words, in code, so a small model gets only the readings that matter and the
/// button under the answer always opens the right screen.
enum DocTopic: String, CaseIterable, Sendable {
    case memory, disk, docker, battery, sleep, heat, cpu, startup, network, prints

    private static let words: [DocTopic: [String]] = [
        .memory: ["memoria", "ram", "swap", "memory"],
        .disk: ["disco", "espaco", "esaco", "espco", "espaso", "espao", "armazen", "cheio", "limp", "lixeira", "liberar", "ocupa", "arquivos grandes",
                "cache", "caches", "ssd", "mudou", "cresceu", "sumiu", "o que mudou", "gb", "disk", "storage", "space", "trash", "clean", "archivos", "almacen", "papelera"],
        .docker: ["docker", "container", "conteiner"],
        .battery: ["bateria", "carga", "carregador", "carregando", "ciclos", "battery", "charg"],
        .sleep: ["dorm", "sono", "de noite", "a noite", "acord", "tampa", "caffeinate", "sleep", "asleep", "overnight", "wake", "duerm"],
        .heat: ["quente", "esquent", "calor", "temperatura", "ventoinha", "superaquec", "aquec", "hot", "heat", "temperature", "fan", "caliente"],
        .cpu: ["cpu", "processo", "processador", "kernel_task", "windowserver", "gastando mais bateria", "consumindo", "process"],
        .startup: ["inicia", "inicio", "login", "segundo plano", "abre sozinh", "abrem sozinh", "launch", "background", "sobra", "startup", "ao ligar"],
        .network: ["porta", "portas", "localhost", "servidor", "conex", "internet", "wifi", "wi-fi", "rede", "port", "network"],
        .prints: ["print", "prints", "captura", "screenshot", "tela que tirei"],
    ]
    /// These would match inside other words ("ram" in "programa"), so they only count whole.
    private static let whole: Set<String> = ["ram", "gb", "fan", "hot", "port", "porta", "portas", "print", "prints", "ssd", "cpu", "space", "rede",
                                             "carga", "clean", "heat", "cache", "caches", "sono", "inicio", "disk", "limp_"]

    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
    }

    static func detect(_ question: String) -> Set<DocTopic> {
        let q = fold(question)
        let terms = Set(q.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.map(String.init))
        return Set(allCases.filter { topic in
            words[topic]!.contains { whole.contains($0) ? terms.contains($0) : q.contains($0) }
        })
    }

    /// Slowness and "what's wrong" need the whole picture.
    static func isBroad(_ question: String) -> Bool {
        let q = fold(question)
        return ["lento", "lerdo", "trava", "devagar", "resumo", "diagnostico", "por onde comec", "o que tem de errado", "tudo bem com", "como esta o mac",
                "como esta meu mac", "esta o meu mac", "slow", "sluggish", "wrong with", "health", "how is my mac", "problema"].contains { q.contains($0) }
    }

    static func asksWhatChanged(_ question: String) -> Bool {
        let q = fold(question)
        return ["mudou", "cresceu", "sumiu", "desde ontem", "changed", "grew", "disappeared"].contains { q.contains($0) }
    }

    /// "Why is it slow?" is about memory, disk, processor and heat, in the order the app ranked them.
    static func isSlowness(_ question: String) -> Bool {
        let q = fold(question)
        return ["lento", "lerdo", "trava", "devagar", "slow", "sluggish", "lentidao"].contains { q.contains($0) }
    }

    var pane: Pane {
        switch self {
        case .memory: .memory
        case .disk: .spaceCheck
        case .docker: .docker
        case .battery, .sleep: .battery
        case .heat: .temperature
        case .cpu: .processes
        case .startup: .startup
        case .network: .ports
        case .prints: .overview
        }
    }

    /// Readings each topic needs, by the names `TriFacts` uses.
    private var factKeys: Set<String> {
        switch self {
        case .memory: ["memoria", "ram_por_app", "apps_mais_memoria"]
        case .disk: ["disco", "o_que_mudou_no_disco", "onde_esta_o_espaco", "lixeira", "snapshots_time_machine", "tela_limpeza", "tela_limpeza_encontrou"]
        case .docker: ["docker", "disco", "ram_por_app"]
        case .battery: ["bateria", "cpu_por_app"]
        case .sleep: ["sono_24h", "bateria"]
        case .heat: ["temperatura", "cpu_por_app", "apps_mais_cpu"]
        case .cpu: ["cpu", "cpu_por_app", "apps_mais_cpu"]
        case .startup: ["itens_de_inicio"]
        case .network: ["portas_abertas"]
        case .prints: ["pasta_dos_prints", "prints_ultimas_24h", "busca_de_prints_encontrou"]
        }
    }

    /// Beginning of the app's own conclusions (`TriFacts.conclusions`) about each topic.
    private var conclusionHeads: [String] {
        switch self {
        case .memory: ["MEMÓRIA"]
        case .disk: ["DISCO", "MUDANÇA", "DOCKER"]
        case .docker: ["DOCKER"]
        case .battery: ["BATERIA", "SONO"]
        case .sleep: ["SONO"]
        case .heat: ["CALOR", "BATERIA QUENTE", "CPU"]
        case .cpu: ["CPU"]
        case .startup: ["INÍCIO"]
        case .network, .prints: []
        }
    }

    static let order = ["mac", "memoria", "ram_por_app", "apps_mais_memoria", "disco", "o_que_mudou_no_disco", "onde_esta_o_espaco", "lixeira", "snapshots_time_machine",
                        "tela_limpeza", "tela_limpeza_encontrou", "docker", "cpu", "cpu_por_app", "apps_mais_cpu", "processo_perguntado",
                        "gpu", "temperatura", "bateria", "sono_24h", "itens_de_inicio", "portas_abertas", "pasta_dos_prints", "prints_ultimas_24h",
                        "busca_de_prints_encontrou", "tendencias", "avisos_que_o_tri_mandou", "conclusoes_do_healthcheck"]

    /// The readings for this question, always in the same order.
    static func select(_ facts: [String: Any], question: String) -> [(key: String, value: Any)] {
        let topics = detect(question)
        let broad = isBroad(question)
        var keys: Set<String> = ["mac", "processo_perguntado"]
        var conclusions = facts["conclusoes_do_healthcheck"] as? [String] ?? []
        if broad {
            if isSlowness(question) { conclusions = Self.conclusions(conclusions, about: slowness) }
            keys.formUnion(["memoria", "ram_por_app", "disco", "cpu_por_app", "tendencias", "conclusoes_do_healthcheck"])
        } else if !topics.isEmpty {
            keys.formUnion(["conclusoes_do_healthcheck"])
            conclusions = Self.conclusions(conclusions, about: topics)
        }
        for topic in topics { keys.formUnion(topic.factKeys) }
        if fold(question).contains("aviso") { keys.insert("avisos_que_o_tri_mandou") }
        return order.filter(keys.contains).compactMap { key in
            if key == "conclusoes_do_healthcheck" { return conclusions.isEmpty ? nil : (key, conclusions.map(withoutNumber)) }
            return facts[key].map { (key, $0) }
        }
    }

    private static let slowness: Set<DocTopic> = [.memory, .disk, .cpu, .heat]

    static func conclusions(_ all: [String], about topics: Set<DocTopic>) -> [String] {
        let heads = topics.flatMap(\.conclusionHeads)
        return all.filter { line in heads.contains { withoutNumber(line).hasPrefix($0) } }
    }

    static func withoutNumber(_ line: String) -> String {
        line.replacingOccurrences(of: #"^\d+\.\s*"#, with: "", options: .regularExpression)
    }

    /// What the app itself concluded, shown above the model's text. nil for greetings and general questions.
    static func verdict(_ facts: [String: Any], question: String) -> String? {
        let all = facts["conclusoes_do_healthcheck"] as? [String] ?? []
        let topics = detect(question)
        if asksWhatChanged(question), let line = all.map(withoutNumber).first(where: { $0.hasPrefix("MUDANÇA") }) { return line }
        if topics.count == 1, let topic = topics.first, !isBroad(question) {
            // The subject itself before the related ones: battery health before sleep, heat before what causes it.
            for head in topic.conclusionHeads {
                if let line = all.map(withoutNumber).first(where: { $0.hasPrefix(head) }) { return line }
            }
        }
        let picked = isSlowness(question) ? conclusions(all, about: slowness).first : isBroad(question) ? all.first : conclusions(all, about: topics).first
        return picked.map(withoutNumber)
    }

    /// Buttons that make sense for the question. A small model offers "empty the Trash" for a hot Mac.
    static func allows(action: String, question: String) -> Bool {
        if DocPrompt.isDefinition(question) || DocPrompt.isGreeting(question) { return false }
        let topics = detect(question), broad = isBroad(question)
        switch action.split(separator: ":").first.map(String.init)?.trimmingCharacters(in: .whitespaces) {
        case "esvaziar_lixeira", "analisar_limpeza": return topics.contains(.disk)
        case "reiniciar_docker": return topics.contains(.docker)
        case "fechar_app": return broad || !topics.isDisjoint(with: [.memory, .cpu, .heat, .battery, .sleep])
        default: return true
        }
    }

    /// One clear topic decides the screen; otherwise the model's suggestion stands.
    static func pane(for question: String) -> Pane? {
        let topics = detect(question)
        if topics.contains(.sleep) { return .battery }
        if topics == [.disk, .docker] { return .docker }
        return topics.count == 1 && !isBroad(question) ? topics.first?.pane : nil
    }
}
