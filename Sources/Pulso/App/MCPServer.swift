import Foundation

/// `HealthCheck --mcp`: a Model Context Protocol server over stdio, so any agent (Claude, Cursor, Codex…) can ask
/// how this Mac is doing. Read-only on purpose: it never deletes, quits or changes anything.
enum MCPServer {
    static let protocolVersion = "2025-06-18"

    struct Tool {
        let name: String
        let description: String
        let arguments: [String: String]
        var required: [String] = []
    }

    static let tools: [Tool] = [
        .init(name: "health_check",
              description: "Diagnóstico completo do Mac: nota de saúde de 0 a 100 e cada problema encontrado (disco, memória, temperatura, bateria, itens de início, sono), com explicação simples.",
              arguments: [:]),
        .init(name: "vitals",
              description: "Sinais vitais agora: modelo do Mac, CPU, memória e swap, disco, temperatura dos sensores, bateria e rede.",
              arguments: [:]),
        .init(name: "ask_about_mac",
              description: "Leituras reais focadas numa pergunta (por exemplo 'por que o Mac está lento?' ou 'o que ocupa meu disco?'). Devolve só fatos medidos, os mesmos que o assistente Doc usa.",
              arguments: ["question": "A pergunta, em qualquer idioma."], required: ["question"]),
        .init(name: "top_apps",
              description: "Apps que mais usam memória e CPU agora, somando todos os processos de cada app.",
              arguments: [:]),
        .init(name: "glossary",
              description: "Explica em linguagem simples um termo técnico do Mac (swap, cache, kernel_task, pressão de memória…).",
              arguments: ["term": "O termo a explicar."], required: ["term"]),
    ]

    @MainActor static func run() -> Never {
        // Anything else that prints must not corrupt the protocol stream: keep the real stdout for replies only.
        let protocolOut = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        let state = State()
        Thread.detachNewThread {
            while let line = readLine(strippingNewline: true) {
                guard let data = line.data(using: .utf8), !line.isEmpty else { continue }
                let done = DispatchSemaphore(value: 0)
                Task { @MainActor in
                    if let reply = await handle(data, state: state) {
                        protocolOut.write(reply + Data("\n".utf8))
                    }
                    done.signal()
                }
                done.wait()
            }
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }

    /// Stores are created lazily, so `initialize` answers instantly.
    @MainActor final class State {
        lazy var system = SystemMonitor()
        lazy var processes = ProcessStore()
        lazy var ports = PortStore()
        lazy var docker = DockerStore()
        lazy var cleanup = CleanupStore()

        /// CPU usage is a difference between two samples, so wait for real ones instead of answering with zeros.
        func warm(docker wantsDocker: Bool = false) async {
            _ = system; _ = processes; _ = ports
            if wantsDocker { await docker.refresh() }
            let limit = Date().addingTimeInterval(8)
            while Date() < limit, system.cpuHistory.isEmpty || !processes.processes.contains(where: \.hasIntervalCPU) {
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    @MainActor static func handle(_ data: Data, state: State) async -> Data? {
        guard let parsed = try? JSONSerialization.jsonObject(with: data) else {
            return encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "JSON inválido"]])
        }
        guard let message = parsed as? [String: Any], let method = message["method"] as? String else {
            let id = (parsed as? [String: Any])?["id"] ?? NSNull()
            return encode(["jsonrpc": "2.0", "id": id, "error": ["code": -32600, "message": "Pedido inválido"]])
        }
        guard let id = message["id"] else { return nil } // notification: no reply
        let params = message["params"] as? [String: Any] ?? [:]
        func result(_ value: Any) -> Data? { encode(["jsonrpc": "2.0", "id": id, "result": value]) }
        func failure(_ code: Int, _ text: String) -> Data? {
            encode(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": text]])
        }

        switch method {
        case "initialize":
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
            return result([
                "protocolVersion": params["protocolVersion"] as? String ?? protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "healthcheck", "title": "HealthCheck", "version": version],
                "instructions": "Leituras do Mac onde o HealthCheck está instalado. Tudo é só leitura. Responda à pessoa em linguagem simples.",
            ])
        case "ping":
            return result([String: Any]())
        case "tools/list":
            return result(["tools": tools.map(schema)])
        case "tools/call":
            guard let name = params["name"] as? String, tools.contains(where: { $0.name == name }) else {
                return failure(-32602, "Ferramenta desconhecida")
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            let text = await call(name, arguments: arguments, state: state)
            return result(["content": [["type": "text", "text": text.body]], "isError": text.isError])
        default:
            return failure(-32601, "Método não suportado: \(method)")
        }
    }

    static func schema(_ tool: Tool) -> [String: Any] {
        [
            "name": tool.name,
            "description": tool.description,
            "inputSchema": [
                "type": "object",
                "properties": tool.arguments.mapValues { ["type": "string", "description": $0] },
                "required": tool.required,
            ] as [String: Any],
            "annotations": ["readOnlyHint": true, "destructiveHint": false, "openWorldHint": false],
        ]
    }

    @MainActor static func call(_ name: String, arguments: [String: Any], state: State) async -> (body: String, isError: Bool) {
        switch name {
        case "glossary":
            let term = (arguments["term"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let found = Glossary.search(term).prefix(3)
            guard !term.isEmpty, !found.isEmpty else { return ("Não há esse termo no glossário do HealthCheck.", false) }
            return (found.map { "\($0.name): \($0.meaning) Na prática: \($0.inPractice)" }.joined(separator: "\n\n"), false)
        case "ask_about_mac":
            guard let question = arguments["question"] as? String, !question.isEmpty else { return ("Falta a pergunta.", true) }
            await state.warm(docker: ["docker", "container", "espaço", "espaco", "disco"].contains { question.lowercased().contains($0) })
            return (await facts(question, state), false)
        case "vitals":
            await state.warm()
            return (await facts("", state), false)
        case "top_apps":
            await state.warm()
            let totals = TriFacts.appTotals(state.processes)
            return (["Mais memória:", totals.memory.joined(separator: "\n"), "", "Mais CPU:", totals.cpu.joined(separator: "\n")]
                .joined(separator: "\n"), false)
        case "health_check":
            await state.warm(docker: true)
            let store = CheckupStore.shared
            await store.run(.init(system: state.system, processes: state.processes, docker: state.docker, cleanup: state.cleanup))
            let label: [Finding.Level: String] = [.critical: "URGENTE", .warning: "ATENÇÃO", .tip: "DICA", .good: "OK"]
            let lines = store.findings.sorted { $0.level > $1.level }.map { "[\(label[$0.level] ?? "")] \($0.title). \($0.detail)" }
            return ((["Nota de saúde: \(store.score)/100"] + lines).joined(separator: "\n"), false)
        default:
            return ("Ferramenta desconhecida.", true)
        }
    }

    @MainActor private static func facts(_ question: String, _ state: State) async -> String {
        let facts = await TriFacts.collect(question: question, system: state.system, processes: state.processes,
                                           ports: state.ports, docker: state.docker, cleanup: state.cleanup)
        return TriFacts.lines(facts).joined(separator: "\n")
    }

    static func encode(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
    }
}
