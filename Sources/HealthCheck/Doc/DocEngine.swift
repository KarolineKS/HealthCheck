import Foundation
import Metal
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers

/// Runs the language model inside the app, on the Mac's GPU. It only turns text into text: it has no way to open
/// files, use the network or run anything.
actor DocEngine {
    enum EngineError: LocalizedError {
        case noGPU, missingLibrary, notLoaded
        var errorDescription: String? {
            switch self {
            case .noGPU: "Este Mac não tem o chip Apple de que o Doc precisa."
            case .missingLibrary: "Esta cópia do HealthCheck está incompleta. Baixe o app de novo."
            case .notLoaded: "O modelo não está carregado."
            }
        }
    }

    /// The instructions are the same in every question: they are processed once and each question starts from a copy.
    private final class Prefix: @unchecked Sendable {
        let tokens: [Int]
        let cache: [KVCache]
        init(tokens: [Int], cache: [KVCache]) { self.tokens = tokens; self.cache = cache }
    }

    private var container: ModelContainer?
    private var prefix: Prefix?
    private static let context: [String: any Sendable] = ["enable_thinking": false]

    /// MLX ends the process when its GPU code file is missing, so look before touching it.
    private static func checkSupport() throws {
        guard MTLCreateSystemDefaultDevice()?.supportsFamily(.apple7) == true else { throw EngineError.noGPU }
        let name = "mlx-swift_Cmlx.bundle"
        let places = [Bundle.main.resourceURL, Bundle.main.bundleURL, Bundle.main.executableURL?.deletingLastPathComponent()]
        guard places.contains(where: { $0.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) } ?? false })
        else { throw EngineError.missingLibrary }
    }

    func load(folder: URL, system: String) async throws {
        try Self.checkSupport()
        Memory.cacheLimit = 256 << 20
        let container = try await loadModelContainer(from: folder, using: DocTokenizerLoader())
        prefix = try await container.perform { context in
            // Whatever two different questions have in common is the fixed part.
            let a = try Self.tokens([["role": "system", "content": system], ["role": "user", "content": "A"]], context.tokenizer)
            let b = try Self.tokens([["role": "system", "content": system], ["role": "user", "content": "1"]], context.tokenizer)
            let common = Array(zip(a, b).prefix { $0 == $1 }.map(\.0))
            let cache = try context.model.newCache(parameters: nil)
            try withError {
                for start in stride(from: 0, to: common.count, by: 512) {
                    let piece = MLXArray(common[start..<min(start + 512, common.count)].map(Int32.init))
                    _ = context.model(piece[.newAxis], cache: cache)
                    eval(cache.flatMap(\.state))
                }
            }
            return Prefix(tokens: common, cache: cache)
        }
        self.container = container
    }

    func unload() {
        container = nil
        prefix = nil
        Memory.clearCache()
    }

    /// Streams the raw text of one answer. Cancelling the calling task stops it.
    func generate(messages: [[String: String]], maxTokens: Int = 460, onText: @escaping @Sendable (String) -> Void) async throws {
        guard let container else { throw EngineError.notLoaded }
        let prefix = prefix
        try await container.perform { context in
            var tokens = try Self.tokens(messages, context.tokenizer)
            var cache: [KVCache]?
            if let prefix, tokens.count > prefix.tokens.count, tokens.starts(with: prefix.tokens) {
                cache = prefix.cache.map { $0.copy() }
                tokens.removeFirst(prefix.tokens.count)
            }
            // Always the most likely word: the same readings give the same answer.
            let parameters = GenerateParameters(maxTokens: maxTokens, temperature: 0, repetitionPenalty: 1.08, repetitionContextSize: 64)
            let input = LMInput(tokens: MLXArray(tokens.map(Int32.init)))
            let (stream, task) = try withError {
                let iterator = try TokenIterator(input: input, model: context.model, cache: cache, parameters: parameters)
                return generateTask(promptTokenCount: tokens.count, modelConfiguration: context.configuration,
                                    tokenizer: context.tokenizer, iterator: iterator)
            }
            for await item in stream {
                if Task.isCancelled { task.cancel(); break }
                if let text = item.chunk { onText(text) }
            }
            await task.value // the GPU must be done before anything else uses the model
        }
        Memory.clearCache()
    }

    private static func tokens(_ messages: [[String: String]], _ tokenizer: any MLXLMCommon.Tokenizer) throws -> [Int] {
        try tokenizer.applyChatTemplate(messages: messages.map { $0 as [String: any Sendable] }, tools: nil, additionalContext: context)
    }
}

/// Reads the tokenizer from the model's folder, never from the network.
private struct DocTokenizerLoader: TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        DocTokenizer(base: try await AutoTokenizer.from(modelFolder: directory))
    }
}

private struct DocTokenizer: MLXLMCommon.Tokenizer, @unchecked Sendable {
    let base: any Tokenizers.Tokenizer

    func encode(text: String, addSpecialTokens: Bool) -> [Int] { base.encode(text: text, addSpecialTokens: addSpecialTokens) }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { base.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
    func convertTokenToId(_ token: String) -> Int? { base.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { base.convertIdToToken(id) }
    var bosToken: String? { base.bosToken }
    var eosToken: String? { base.eosToken }
    var unknownToken: String? { base.unknownToken }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        try base.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
    }
}
