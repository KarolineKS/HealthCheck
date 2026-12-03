import Foundation

enum TriTopic: String {
    case overview, battery, temperature, memory, disk, network, windows, performance, docker, prints, downloads, storageAdvice, general, unsupported

    static func classify(_ question: String, previous: Self? = nil) -> Self {
        let folded = question.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
        let terms = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let q = " " + terms.joined(separator: " ") + " "
        func has(_ words: [String]) -> Bool { words.contains { q.contains(" \($0) ") } }
        let first = terms.first ?? ""
        let educational = ["como", "por", "o", "qual", "explique"].contains(first)
        let own = has(["meu", "minha", "neste", "nesse", "agora", "tenho", "hoje"])
        let advisory = ["como", "qual", "quais", "onde", "posso", "consigo", "explique", "quero", "preciso", "gostaria"].contains(first)
            || q.hasPrefix(" o que ") || q.hasPrefix(" da para ") || q.hasPrefix(" me ajuda ")
        // Requests for action stay blocked. Guidance about reviewing storage is read-only.
        if has(["execute","rode","apague","delete","envie","instale","reinicie","desligue","sudo","hackear"])
            || (!advisory && has(["otimize","otimizar","limpe","limpa","limpar","libere","liberar","apagar","deletar"])) {
            return .unsupported
        }
        let storage = has(["disco","armazenamento","espaco","espaço","esaco","espco","espaso","espao","ssd"])
        let followUps: Set<String> = ["e agora","e ai","o que eu faco","qual o proximo passo","onde vejo isso","e onde vejo","como vejo isso","me explica melhor","pode explicar melhor","o que significa isso"]
        if followUps.contains(terms.joined(separator: " ")), let previous, previous != .general && previous != .unsupported {
            return previous == .disk ? .storageAdvice : previous
        }
        if advisory && (storage || has(["limpeza"])) &&
            has(["otimizar","otimizo","limpar","liberar","recuperar","economizar","ganhar","revisar","limpeza","apagar"]) {
            return .storageAdvice
        }
        if has(["print","prints","captura","capturas","screenshot","screenshots"]) &&
            has(["onde","achei","achar","encontrar","ficam","ficou","salvo","salvos","salvou","recente","recentes","tirar","tirei","fiz","pra onde"]) {
            return .prints
        }
        if has(["download","downloads","baixei","baixados","baixo"]) &&
            has(["onde","achar","encontro","achando","procuro","buscar","ficam","ficou","sumiram","sumiu","acabei"]) {
            return .downloads
        }
        if has(["bateria","ciclos"]) && has(["saude","capacidade","ciclos"]) && has(["ver","vejo","olho","consultar","esta","ta","quanto","quantos"]) {
            return .battery
        }
        if !own && educational && (q.hasPrefix(" como ") || q.hasPrefix(" o que ") ||
            q.hasPrefix(" explique ") || (q.hasPrefix(" qual ") && has(["diferenca","funcao","significado"]))) {
            return has(["mac","macos","finder","apple","bateria","cpu","gpu","memoria","ram","swap","disco","armazenamento","icloud","porta","rede","temperatura","dock","aplicativo","app","janela","janelas","docker","teclado","captura","monitor","ventoinha","processos","impressora","bluetooth","energia","energia baixa","wi fi","wifi","safari","time machine","brilho","notificacoes","arquivo","arquivos"]) ? .general : .unsupported
        }
        if has(["bateria","ciclos","autonomia","carregando","descarga","watts","carregador","tomada"]) { return .battery }
        if has(["temperatura","graus","termica","quente","calor","ventoinha","aquecendo","esquentando"]) { return .temperature }
        if has(["janelas","janela"]) { return .windows }
        if has(["memoria","ram","swap"]) { return .memory }
        if storage { return .disk }
        if has(["porta","portas","rede","conexao","conexoes","tcp","udp"]) { return .network }
        if has(["docker","container","containers"]) { return .docker }
        if has(["cpu","processos","processo","lento","lentidao","travando","desempenho"]) { return .performance }
        if has(["mac","resumo","panorama","insights"]) { return .overview }
        return .unsupported
    }
}

enum TriLocalModel {
    private struct Output: Decodable { let answer: String }

    static func answer(question: String) async -> String? {
        let clean = String(question.prefix(512))
        return await Task.detached(priority: .utility) { call(clean) }.value
    }

    private static func call(_ question: String) -> String? {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer/Pulso/.mlx")
        let exe = base.appendingPathComponent("venv/bin/python")
        guard FileManager.default.isExecutableFile(atPath: exe.path),
              let script = Bundle.main.url(forResource: "tri_general", withExtension: "py") else { return nil }
        let job = Process()
        let input = Pipe()
        let output = Pipe()
        let done = DispatchSemaphore(value: 0)
        let captured = ByteCapture()
        job.executableURL = exe
        job.arguments = [script.path, "--cache", base.appendingPathComponent("hf").path]
        // Deliberately avoid inheriting credential-bearing variables.
        job.environment = ["HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
                           "HF_HUB_DISABLE_IMPLICIT_TOKEN": "1", "PYTHONNOUSERSITE": "1",
                           "HOME": "/var/empty", "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        job.standardInput = input
        job.standardOutput = output
        job.standardError = FileHandle.nullDevice
        job.terminationHandler = { _ in done.signal() }

        do {
            try job.run()
            try? output.fileHandleForWriting.close()
            try input.fileHandleForWriting.write(contentsOf: Data(question.utf8))
            try input.fileHandleForWriting.close()
        } catch {
            if job.isRunning { job.terminate() }
            return nil
        }
        let readerDone = DispatchSemaphore(value: 0)
        let readEnd = output.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            defer { try? readEnd.close(); readerDone.signal() }
            do {
                while let chunk = try readEnd.read(upToCount: 1024), !chunk.isEmpty {
                    if !captured.append(chunk) { break }
                }
            } catch { }
        }
        if done.wait(timeout: .now() + 25) == .timedOut {
            if job.isRunning { job.terminate() }
            return nil
        }
        guard readerDone.wait(timeout: .now() + 1) == .success, job.terminationStatus == 0,
              let bytes = captured.result(),
              let item = try? JSONDecoder().decode(Output.self, from: bytes) else { return nil }
        let text = item.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return String(text.prefix(1200))
    }

    private final class ByteCapture: @unchecked Sendable {
        private var bytes = Data()
        private var overflow = false
        private let lock = NSLock()
        func append(_ chunk: Data) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if bytes.count + chunk.count > 16_384 { overflow = true; return false }
            bytes.append(chunk)
            return true
        }
        func result() -> Data? {
            lock.lock()
            defer { lock.unlock() }
            return overflow ? nil : bytes
        }
    }
}
