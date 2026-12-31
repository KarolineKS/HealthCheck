import Foundation

/// `HealthCheck --testar-doc <perguntas.json>`: asks each question with this Mac's readings and prints one JSON line per
/// answer, with the times. For comparing versions of the Doc; nothing is changed or saved.
enum DocCLI {
    static var requested: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--testar-doc"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    @MainActor static func run(_ path: String) -> Never {
        Task { @MainActor in
            guard let data = FileManager.default.contents(atPath: path),
                  let questions = try? JSONDecoder().decode([String].self, from: data) else {
                print("Não consegui ler a lista de perguntas."); exit(2)
            }
            let state = MCPServer.State()
            await state.warm(docker: true)
            await CheckupStore.shared.run(.init(system: state.system, processes: state.processes, docker: state.docker, cleanup: state.cleanup))
            let brain = TriBrain.shared
            for (index, question) in questions.enumerated() {
                let facts = await TriFacts.collect(question: question, system: state.system, processes: state.processes,
                                                   ports: state.ports, docker: state.docker, cleanup: state.cleanup)
                let start = Date()
                var text = "", first: Double?, answer = TriBrain.Answer()
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    Task { @MainActor in
                        let id = await brain.ask(question, facts: facts, history: []) { event in
                            switch event {
                            case .delta(let piece): text += piece; first = first ?? Date().timeIntervalSince(start)
                            case .done(let result): answer = result; if result.isEmpty { text = "(resposta básica do app)" }; done.resume()
                            }
                        }
                        if id == nil { text = brain.isShortOfMemory ? "SEM MODELO: memória no limite" : "SEM MODELO: \(brain.state)"; done.resume() }
                    }
                }
                let line: [String: Any] = [
                    "n": index + 1, "pergunta": question, "resposta": text, "tela": answer.pane ?? "", "acoes": answer.actions,
                    "sugestoes": answer.suggestions, "frases_retiradas": answer.removed, "conclusao": DocTopic.verdict(facts, question: question) ?? "",
                    "primeira_palavra_s": (first ?? 0).rounded(to: 2), "total_s": Date().timeIntervalSince(start).rounded(to: 2),
                    "leituras": DocPrompt.userText(question: question, facts: facts),
                ]
                if let json = MCPServer.encode(line) { print(String(decoding: json, as: UTF8.self)); fflush(stdout) }
            }
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }
}

private extension Double {
    func rounded(to places: Int) -> Double { let p = Foundation.pow(10, Double(places)); return (self * p).rounded() / p }
}
