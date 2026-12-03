import Foundation
import Observation

/// Keeps the local language model loaded in one Python process and streams answers from it.
/// The model only produces text: it gets a snapshot of readings and has no way to run anything.
@Observable @MainActor
final class TriBrain {
    static let shared = TriBrain()

    enum State: Equatable { case idle, loading, ready, unavailable(String) }

    private(set) var state: State = .idle
    private(set) var modelName = ""

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var handlers: [String: (Event) -> Void] = [:]
    @ObservationIgnored private var waitingForReady: [CheckedContinuation<Bool, Never>] = []

    enum Event { case delta(String), done(pane: String?, actions: [String], suggestions: [String]) }

    static let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer/Pulso/.mlx")

    var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: Self.base.appendingPathComponent("venv/bin/python").path) && script != nil
    }

    private var script: URL? {
        if let bundled = Bundle.main.url(forResource: "tri_server", withExtension: "py") { return bundled }
        let local = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer/Pulso/scripts/tri_server.py")
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }

    /// Starts loading the model in the background so the first answer is quick.
    func warmUp() {
        guard state == .idle, isInstalled, let script else {
            if !isInstalled { state = .unavailable("O modelo local do Tri não está instalado.") }
            return
        }
        let job = Process()
        job.executableURL = Self.base.appendingPathComponent("venv/bin/python")
        job.arguments = ["-I", script.path, "--cache", Self.base.appendingPathComponent("hf").path]
        // No credentials or user environment reach the model process.
        job.environment = ["HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
                           "PYTHONNOUSERSITE": "1", "HOME": "/var/empty", "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        let stdin = Pipe(), stdout = Pipe()
        job.standardInput = stdin
        job.standardOutput = stdout
        job.standardError = FileHandle.nullDevice

        let buffer = Lines()
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            for line in buffer.append(data) {
                guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                Task { @MainActor in self?.receive(json) }
            }
        }
        job.terminationHandler = { [weak self] _ in
            stdout.fileHandleForReading.readabilityHandler = nil
            Task { @MainActor in self?.terminated() }
        }
        do {
            try job.run()
            process = job
            input = stdin.fileHandleForWriting
            state = .loading
        } catch {
            state = .unavailable("Não deu para iniciar o modelo: \(error.localizedDescription)")
        }
    }

    /// Stops the answer being written; what was already written stays.
    func cancel(_ id: String) {
        guard let input, var data = try? JSONSerialization.data(withJSONObject: ["cancel": id]) else { return }
        data.append(0x0A)
        try? input.write(contentsOf: data)
    }

    /// Streams the answer through `onEvent`. Returns the request id, or nil when the model is not available.
    func ask(_ question: String, facts: [String: Any], history: [(String, String)],
             onEvent: @escaping (Event) -> Void) async -> String? {
        if state == .idle { warmUp() }
        if state == .loading {
            let ready = await withCheckedContinuation { waitingForReady.append($0) }
            guard ready else { return nil }
        }
        guard state == .ready, let input else { return nil }
        Self.requestGPU(true)

        let id = UUID().uuidString
        let payload: [String: Any] = [
            "id": id, "question": question, "facts": facts,
            "history": history.suffix(4).map { ["q": $0.0, "a": $0.1] },
        ]
        guard JSONSerialization.isValidJSONObject(payload),
              var data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        data.append(0x0A)
        handlers[id] = onEvent
        do { try input.write(contentsOf: data) } catch { handlers[id] = nil; return nil }
        return id
    }

    private func receive(_ json: [String: Any]) {
        if let status = json["status"] as? String {
            if status == "pronto" {
                state = .ready
                modelName = json["model"] as? String ?? ""
                waitingForReady.forEach { $0.resume(returning: true) }
            } else {
                state = .unavailable(json["message"] as? String ?? "O modelo não carregou.")
                waitingForReady.forEach { $0.resume(returning: false) }
            }
            waitingForReady.removeAll()
            return
        }
        guard let id = json["id"] as? String, let handler = handlers[id] else { return }
        if let delta = json["delta"] as? String { handler(.delta(delta)) }
        if json["done"] as? Bool == true {
            handler(.done(pane: json["pane"] as? String, actions: json["actions"] as? [String] ?? [],
                          suggestions: json["suggestions"] as? [String] ?? []))
            handlers[id] = nil
            if handlers.isEmpty { Self.requestGPU(false) }
        }
    }

    private func terminated() {
        Self.requestGPU(false)
        for handler in handlers.values { handler(.done(pane: nil, actions: [], suggestions: [])) }
        handlers.removeAll()
        waitingForReady.forEach { $0.resume(returning: false) }
        waitingForReady.removeAll()
        process = nil
        input = nil
        if case .unavailable = state { return }
        state = .idle // next question starts it again
    }

    func shutdown() { process?.terminate() }

    /// Asks Busca de Prints to pause its indexing while Tri is answering, so the answer comes fast.
    static func requestGPU(_ needed: Bool) {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BuscaDePrints", isDirectory: true)
        let flag = folder.appendingPathComponent("pausar")
        if needed {
            guard FileManager.default.fileExists(atPath: folder.path) else { return }
            FileManager.default.createFile(atPath: flag.path, contents: Data("Tri".utf8))
        } else {
            try? FileManager.default.removeItem(at: flag)
        }
    }

    private final class Lines: @unchecked Sendable {
        private var pending = Data()
        private let lock = NSLock()
        func append(_ data: Data) -> [String] {
            lock.lock(); defer { lock.unlock() }
            pending.append(data)
            var lines: [String] = []
            while let newline = pending.firstIndex(of: 0x0A) {
                lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
                pending.removeSubrange(pending.startIndex...newline)
            }
            return lines
        }
    }
}
