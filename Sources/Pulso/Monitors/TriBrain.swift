import Foundation
import Observation

/// The Doc's model as the screens see it: is it here, is it awake, and one answer at a time.
/// The model only produces text: it gets a snapshot of readings and has no way to run anything.
@Observable @MainActor
final class TriBrain {
    static let shared = TriBrain()

    enum State: Equatable { case notInstalled, idle, loading, ready, unavailable(String) }

    struct Answer {
        var pane: String?
        var actions: [String] = []
        var suggestions: [String] = []
        /// Sentences left out because a number in them wasn't in the readings.
        var removed = 0
        /// Nothing the model wrote could be shown: the basic answer goes in its place.
        var isEmpty = false
    }

    enum Event { case delta(String), done(Answer) }

    private(set) var state: State = .notInstalled
    private(set) var installed: DocModel?
    /// The last question got a basic answer because the Mac had no memory left for the model.
    private(set) var isShortOfMemory = false

    @ObservationIgnored private let engine = DocEngine()
    @ObservationIgnored private var folder: URL?
    @ObservationIgnored private var loading: Task<Bool, Never>?
    @ObservationIgnored private var answers: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var rest: Task<Void, Never>?

    /// The model takes 1 to 3 GB of memory, so it goes away after a while without questions.
    static let idleTime: Duration = .seconds(600)

    @ObservationIgnored private var pressure: (any DispatchSourceMemoryPressure)?

    init() {
        look()
        // When the Mac runs out of memory, the person's apps come first: give the model's 1 to 3 GB back right away.
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .main)
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                guard let self, self.state == .ready, self.answers.isEmpty else { return }
                await self.unload()
            }
        }
        source.resume()
        pressure = source
    }

    var isInstalled: Bool { installed != nil }

    private func look() {
        let found = DocLibrary.installed()
        installed = found?.model
        folder = found?.folder
        state = found == nil ? .notInstalled : .idle
    }

    /// Called after installing, removing or choosing another model.
    func modelChanged() {
        Task {
            await unload()
            look()
        }
    }

    /// Loads the model ahead of the first question, unless the Mac is already short of memory.
    func warmUp() {
        guard state == .idle, MemoryReader.read().pressure == .normal else { return }
        Task { _ = await load() }
    }

    private func load() async -> Bool {
        if state == .ready { return true }
        if let loading { return await loading.value }
        guard let folder, state == .idle else { return false }
        isShortOfMemory = MemoryReader.read().pressure == .critical
        guard !isShortOfMemory else { return false }
        state = .loading
        let engine = engine
        let task = Task { () -> Bool in
            do {
                try await engine.load(folder: folder, system: DocPrompt.system)
                state = .ready
                scheduleRest()
                return true
            } catch {
                state = .unavailable(error.localizedDescription)
                return false
            }
        }
        loading = task
        let ok = await task.value
        loading = nil
        return ok
    }

    func unload() async {
        rest?.cancel()
        _ = await loading?.value
        for task in answers.values { task.cancel() }
        for task in answers.values { await task.value }
        await engine.unload()
        if state == .ready { state = .idle }
    }

    private func scheduleRest() {
        rest?.cancel()
        rest = Task {
            try? await Task.sleep(for: Self.idleTime)
            guard !Task.isCancelled, answers.isEmpty else { return }
            await engine.unload()
            if state == .ready { state = .idle }
        }
    }

    /// Stops the answer being written; what was already written stays.
    func cancel(_ id: String) { answers[id]?.cancel() }

    /// Streams the answer through `onEvent`. Returns the request id, or nil when the model is not available.
    func ask(_ question: String, facts: [String: Any], history: [(String, String)],
             onEvent: @escaping (Event) -> Void) async -> String? {
        guard await load() else { return nil }
        rest?.cancel()
        Self.requestGPU(true)

        let id = UUID().uuidString
        let messages = DocPrompt.messages(question: question, facts: facts, history: history)
        let check = DocNumberCheck(sources: messages.dropFirst().map { $0["content"] ?? "" } + [DocPrompt.knowledge])
        let engine = engine
        answers[id] = Task {
            let (stream, feed) = AsyncThrowingStream<String, Error>.makeStream()
            let writer = Task {
                do {
                    try await engine.generate(messages: messages) { feed.yield($0) }
                    feed.finish()
                } catch { feed.finish(throwing: error) }
            }
            var reader = DocReplyReader(check: check)
            var wrote = false, problem = false
            func show(_ text: String) {
                guard !text.isEmpty else { return }
                wrote = true
                onEvent(.delta(text))
            }
            await withTaskCancellationHandler {
                do { for try await text in stream { show(reader.add(text)) } } catch { problem = true }
                await writer.value
            } onCancel: { writer.cancel() }
            show(reader.finish())
            let stopped = Task.isCancelled
            if !wrote, !stopped, problem { onEvent(.delta("Tive um problema para responder agora. Tenta de novo.")) }
            onEvent(.done(Answer(pane: DocTopic.pane(for: question)?.rawValue ?? reader.pane, actions: reader.actions.filter { DocTopic.allows(action: $0, question: question) },
                                 suggestions: reader.suggestions, removed: reader.removed, isEmpty: !wrote && !stopped && !problem)))
            answers[id] = nil
            if answers.isEmpty { Self.requestGPU(false); scheduleRest() }
        }
        return id
    }

    /// Asks Busca de Prints to pause its indexing while Doc is answering, so the answer comes fast.
    static func requestGPU(_ needed: Bool) {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BuscaDePrints", isDirectory: true)
        let flag = folder.appendingPathComponent("pausar")
        if needed {
            guard FileManager.default.fileExists(atPath: folder.path) else { return }
            FileManager.default.createFile(atPath: flag.path, contents: Data("Doc".utf8))
        } else {
            try? FileManager.default.removeItem(at: flag)
        }
    }
}
