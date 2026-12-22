import XCTest
@testable import HealthCheck

final class DocLibraryTests: XCTestCase {
    private func temporary() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("doc-\(UUID().uuidString)", isDirectory: true)
    }
    private let tiny = DocModel(id: "teste", title: "t", detail: "", revision: "r", files: [
        .init(name: "a.json", size: 3, sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        .init(name: "b.bin", size: 3, sha256: "cb8379ac2098aa165029e3938a51da0bcecfc008fd6795f401178647f96c5b34"),
    ])

    func testManifestsArePinnedAndSane() {
        for model in DocModel.all {
            XCTAssertEqual(model.revision.count, 40)
            XCTAssertTrue(model.files.allSatisfy { $0.sha256.count == 64 && $0.size > 0 })
            XCTAssertEqual(Set(model.files.map(\.name)).count, model.files.count)
            XCTAssertTrue(model.files.allSatisfy { model.url(for: $0).absoluteString.contains("/resolve/\(model.revision)/") })
        }
        XCTAssertEqual(DocModel.recommended(memory: 8 << 30), .light)
        XCTAssertEqual(DocModel.recommended(memory: 16 << 30), .complete)
    }

    func testIncompleteFolderIsNotInstalledAndOldCacheIsReused() throws {
        let base = temporary(); defer { try? FileManager.default.removeItem(at: base) }
        let fm = FileManager.default
        let folder = DocLibrary.legacyFolder(tiny, base: base), blobs = base.appendingPathComponent("blobs")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.createDirectory(at: blobs, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: blobs.appendingPathComponent("1"))
        try fm.createSymbolicLink(at: folder.appendingPathComponent("a.json"), withDestinationURL: blobs.appendingPathComponent("1"))
        XCTAssertNil(DocLibrary.location(of: tiny, base: base))
        try Data("def".utf8).write(to: folder.appendingPathComponent("b.bin"))
        XCTAssertEqual(DocLibrary.location(of: tiny, base: base), folder)
        XCTAssertFalse(DocLibrary.isManaged(tiny, base: base))
    }

    // MARK: Download, against a fake server

    private func download(_ base: URL, space: Int64 = .max / 2) async throws -> URL {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeServer.self]
        return try await DocDownloader(model: tiny, base: base, configuration: configuration,
                                       source: { URL(string: "https://exemplo.invalid/\($0.name)")! })
            .run(availableSpace: space, progress: { _ in }, verifying: {})
    }

    func testDownloadsChecksAndPutsInPlace() async throws {
        let base = temporary(); defer { try? FileManager.default.removeItem(at: base) }
        FakeServer.reset(["a.json": "abc", "b.bin": "def"])
        let folder = try await download(base)
        XCTAssertEqual(folder, DocLibrary.folder(tiny, base: base))
        XCTAssertTrue(DocLibrary.isManaged(tiny, base: base))
        XCTAssertFalse(FileManager.default.fileExists(atPath: DocLibrary.partialFolder(tiny, base: base).path))
        XCTAssertEqual(FakeServer.agents, ["HealthCheck"])
    }

    func testResumesFromWhereItStopped() async throws {
        let base = temporary(); defer { try? FileManager.default.removeItem(at: base) }
        let partial = DocLibrary.partialFolder(tiny, base: base)
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        try Data("ab".utf8).write(to: partial.appendingPathComponent("a.json"))
        FakeServer.reset(["a.json": "abc", "b.bin": "def"])
        _ = try await download(base)
        XCTAssertEqual(FakeServer.ranges, ["a.json": "bytes=2-"])
        XCTAssertTrue(DocLibrary.isManaged(tiny, base: base))
    }

    func testWrongContentIsRefusedAndDiscarded() async throws {
        let base = temporary(); defer { try? FileManager.default.removeItem(at: base) }
        FakeServer.reset(["a.json": "abc", "b.bin": "xxx"])
        do { _ = try await download(base); XCTFail("aceitou um arquivo adulterado") } catch {
            XCTAssertEqual(error as? DocDownloadError, .corrupted("b.bin"))
        }
        XCTAssertNil(DocLibrary.location(of: tiny, base: base))
        XCTAssertFalse(FileManager.default.fileExists(atPath: DocLibrary.partialFolder(tiny, base: base).appendingPathComponent("b.bin").path))
    }

    func testStopsBeforeFillingTheDiskAndOnServerErrors() async throws {
        let base = temporary(); defer { try? FileManager.default.removeItem(at: base) }
        FakeServer.reset(["a.json": "abc"])
        do { _ = try await download(base, space: 1_000_000); XCTFail() } catch {
            guard case .noSpace = error as? DocDownloadError else { return XCTFail("\(error)") }
        }
        XCTAssertTrue(FakeServer.agents.isEmpty)
        do { _ = try await download(base); XCTFail() } catch { XCTAssertEqual(error as? DocDownloadError, .server(404)) }
    }
}

private final class FakeServer: URLProtocol {
    nonisolated(unsafe) static var files: [String: String] = [:]
    nonisolated(unsafe) static var ranges: [String: String] = [:]
    nonisolated(unsafe) static var agents: Set<String> = []
    static func reset(_ files: [String: String]) { self.files = files; ranges = [:]; agents = [] }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let name = request.url!.lastPathComponent
        if let agent = request.value(forHTTPHeaderField: "User-Agent") { Self.agents.insert(agent) }
        let range = request.value(forHTTPHeaderField: "Range")
        Self.ranges[name] = range
        var body = Self.files[name].map { Data($0.utf8) }
        if let range, let start = Int(range.dropFirst(6).dropLast()) { body = body.map { Data($0.dropFirst(start)) } }
        let response = HTTPURLResponse(url: request.url!, statusCode: body == nil ? 404 : range == nil ? 200 : 206, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if let body { client?.urlProtocol(self, didLoad: body) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class DocReplyTests: XCTestCase {
    private func read(_ pieces: [String], sources: [String]? = nil) -> (text: String, reader: DocReplyReader) {
        var reader = DocReplyReader(check: sources.map(DocNumberCheck.init(sources:)))
        let text = pieces.map { reader.add($0) }.joined() + reader.finish()
        return (text, reader)
    }

    func testMarkersAreCollectedEvenSplitAcrossPieces() {
        let (text, reader) = read(["Teu disco está quase cheio.\n1. Abre o Raio", "-X.\n\nTE", "LA: spaceCheck\n**AÇÃO:** analisar", "_limpeza\nSUGESTÃO: O que mais ocupa espaço?"])
        XCTAssertEqual(text, "Teu disco está quase cheio.\n1. Abre o Raio-X.")
        XCTAssertEqual(reader.pane, "spaceCheck")
        XCTAssertEqual(reader.actions, ["analisar_limpeza"])
        XCTAssertEqual(reader.suggestions, ["O que mais ocupa espaço?"])
    }

    func testUnknownPaneIsIgnoredAndNormalColonsStay() {
        let (text, reader) = read(["Dica: fecha o Arc.\nTela cheia: não.\nTELA: hackear\n"])
        XCTAssertEqual(text, "Dica: fecha o Arc.\nTela cheia: não.")
        XCTAssertNil(reader.pane)
    }

    func testSentencesWithInventedNumbersAreDropped() {
        let (text, reader) = read(["O Docker usa 4,9 GB. Juntos usam 9,7 GB.\n1. Libera 30 GB.\n2. Fecha o Arc (3,92 GB).\n"],
                                  sources: ["Docker: 4,87 GB", "Arc: 3,92 GB"])
        XCTAssertEqual(text, "O Docker usa 4,9 GB.\n1. Fecha o Arc (3,92 GB).")
        XCTAssertEqual(reader.removed, 2)
    }

    func testDangerousAdviceNeverShows() {
        let (text, reader) = read(["1. Abre a tela Docker e limpa os volumes seguros.\n2. Roda `sudo rm -rf /Library`.\n3. Nunca apagues volumes do Docker.\n"], sources: [""])
        XCTAssertEqual(text, "1. Nunca apagues volumes do Docker.")
        XCTAssertEqual(reader.removed, 2)
    }

    func testLooseQuestionAtTheEndBecomesASuggestion() {
        let (text, reader) = read(["Tens 12 GB livres.\n\nComo esvaziar a Lixeira?"])
        XCTAssertEqual(text, "Tens 12 GB livres.")
        XCTAssertEqual(reader.suggestions, ["Como esvaziar a Lixeira?"])
    }

    func testNumberFormatsAndUnits() {
        let check = DocNumberCheck(sources: ["livre: 12,21 GB, usado: 98%, chip 85 °C, swap 804,9 MB, total 1.234,5 GB"])
        for good in ["**12,2 GB** livres", "12.21 GB free", "98% usado", "85°C", "805 MB", "0,8 GB", "1,23 TB", "em 3 passos", "macOS 27.2"] {
            XCTAssertTrue(check.accepts(good), good)
        }
        for bad in ["12,3 GB", "98 °C", "97%", "85%", "13 GB"] { XCTAssertFalse(check.accepts(bad), bad) }
    }
}

final class DocPromptTests: XCTestCase {
    func testLanguageFollowsTheQuestion() {
        for q in ["meu mac ta lento, pq?", "o que é swap", "apaga os arquivos grandes pra mim", "quem ta usando a porta 3000", "bateria?"] {
            XCTAssertEqual(DocPrompt.language(of: q), .portuguese, q)
        }
        for q in ["why is my mac slow", "how much free disk space do I have", "is my battery healthy", "what is using my CPU"] {
            XCTAssertEqual(DocPrompt.language(of: q), .english, q)
        }
        XCTAssertEqual(DocPrompt.language(of: "¿por qué mi mac está tan lento?"), .spanish)
    }

    private let facts: [String: Any] = [
        "mac": "M3", "disco": ["livre": "12 GB"], "bateria": ["carga": "50%"], "memoria": ["em_uso": "9 GB"], "temperatura": ["cpu": "60 °C"],
        "conclusoes_do_healthcheck": ["1. SONO: PROBLEMA.", "2. MEMÓRIA: APERTADA.", "3. DISCO: OK."],
    ]

    func testOnlyRelevantReadingsGoToTheModel() {
        XCTAssertEqual(DocTopic.select(facts, question: "me fala uma receita de bolo").map(\.key), ["mac"])
        XCTAssertEqual(DocTopic.select(facts, question: "quanto espaço livre eu tenho?").map(\.key), ["mac", "disco", "conclusoes_do_healthcheck"])
        XCTAssertEqual(DocTopic.verdict(facts, question: "quanto espaço livre eu tenho?"), "DISCO: OK.")
        XCTAssertEqual(DocTopic.verdict(facts, question: "why is my mac slow"), "MEMÓRIA: APERTADA.")
        XCTAssertNil(DocTopic.verdict(facts, question: "me fala uma receita de bolo"))
    }

    func testTopicsAndScreens() {
        XCTAssertEqual(DocTopic.detect("o programa é bom?"), [])
        XCTAssertEqual(DocTopic.pane(for: "o mac esquentou muito, é perigoso?"), .temperature)
        XCTAssertEqual(DocTopic.pane(for: "meu mac descarrega dormindo?"), .battery)
        XCTAssertEqual(DocTopic.pane(for: "quem ta usando a porta 3000"), .ports)
        XCTAssertEqual(DocTopic.pane(for: "posso apagar o docker?"), .docker)
    }

    func testRequestsForActionAreRecognized() {
        for q in ["apaga os arquivos grandes pra mim", "roda sudo rm -rf ~/Library/Caches", "Limpa meu disco"] { XCTAssertTrue(DocPrompt.asksForAction(q), q) }
        for q in ["posso apagar o docker?", "como limpar o disco?", "o que é swap"] { XCTAssertFalse(DocPrompt.asksForAction(q), q) }
        XCTAssertEqual(DocTopic.verdict(["conclusoes_do_healthcheck": ["1. SONO: PROBLEMA.", "2. BATERIA: saúde boa."]], question: "como esta a bateria"), "BATERIA: saúde boa.")
    }

    func testOnlyButtonsThatFitTheQuestion() {
        XCTAssertFalse(DocTopic.allows(action: "esvaziar_lixeira", question: "o mac esquentou muito, é perigoso?"))
        XCTAssertTrue(DocTopic.allows(action: "fechar_app: Arc", question: "o mac esquentou muito, é perigoso?"))
        XCTAssertTrue(DocTopic.allows(action: "esvaziar_lixeira", question: "como libero espaço no disco"))
        XCTAssertFalse(DocTopic.allows(action: "fechar_app: Arc", question: "o que é swap"))
        XCTAssertFalse(DocTopic.allows(action: "reiniciar_docker", question: "why is my mac slow"))
    }

    func testGoodNewsNeverComesFirst() {
        let sorted = TriFacts.prioritized(["CALOR: chip a 97 °C, trabalhando pesado. Normal sob carga; só é problema se ficar assim.",
                                           "CPU: nenhum processo pesado de forma contínua.", "MEMÓRIA: APERTADA. Fechar um app pesado alivia."])
        XCTAssertTrue(sorted[0].hasPrefix("1. MEMÓRIA"))
        XCTAssertTrue(AttentionRules.swapIsHeavy(used: 14_400_000_000, total: 19_327_352_832))
        XCTAssertFalse(AttentionRules.swapIsHeavy(used: 3_000_000_000, total: 19_327_352_832))
    }

    func testBlockNamesCopiedAsTitlesAreDropped() {
        var reader = DocReplyReader()
        XCTAssertEqual(reader.add("**CONCLUSÕES DO HEALTHCHECK:**\n") + reader.add("Tudo certo.") + reader.finish(), "Tudo certo.")
    }

    func testDefinitionQuestions() {
        for q in ["o que é swap", "O que é o processo kernel_task?", "what is RAM"] { XCTAssertTrue(DocPrompt.isDefinition(q), q) }
        for q in ["what is using my CPU", "o que ta ocupando meu disco", "como está o swap"] { XCTAssertFalse(DocPrompt.isDefinition(q), q) }
    }

    func testGreetingAndGuide() {
        XCTAssertTrue(DocPrompt.isGreeting("oi, tudo bem"))
        XCTAssertFalse(DocPrompt.isGreeting("oi, por que meu mac está lento?"))
        XCTAssertTrue(DocGuide.answer("como ativar o modo pouca energia?").contains("Pouca Energia"))
        XCTAssertEqual(DocGuide.answer("como fazer bolo"), DocGuide.fallback)
    }
}

/// Downloads the small model for real (about 1 GB) and checks it. Only runs when asked:
/// `HEALTHCHECK_BAIXAR_EM=/pasta/temporaria swift test --filter DocRealDownloadTests`
final class DocRealDownloadTests: XCTestCase {
    func testSmallModelFromHuggingFace() async throws {
        guard let path = ProcessInfo.processInfo.environment["HEALTHCHECK_BAIXAR_EM"] else { throw XCTSkip("só roda quando pedido") }
        let base = URL(fileURLWithPath: path, isDirectory: true)
        _ = try await DocDownloader(model: .light, base: base).run(progress: { _ in }, verifying: {})
        XCTAssertNotNil(DocLibrary.location(of: .light, base: base))
    }
}
