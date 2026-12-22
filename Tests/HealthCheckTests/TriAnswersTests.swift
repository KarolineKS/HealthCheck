import XCTest
@testable import HealthCheck

final class TriAnswersTests: XCTestCase {
    func testMacFactsNeverGoToEducationalModel() {
        XCTAssertEqual(TriTopic.classify("Como está minha bateria?"), .battery)
        XCTAssertEqual(TriTopic.classify("Qual a temperatura do meu Mac?"), .temperature)
        XCTAssertEqual(TriTopic.classify("Quanto espaço livre eu tenho?"), .disk)
        XCTAssertEqual(TriTopic.classify("Quantas janelas estão abertas?"), .windows)
        XCTAssertEqual(TriTopic.classify("Por que meu Mac está lento?"), .performance)
        XCTAssertEqual(TriTopic.classify("Qual minha pressão de memória?"), .memory)
    }

    func testReadOnlyAndEducationalScope() {
        XCTAssertEqual(TriTopic.classify("O que é memória unificada?"), .general)
        XCTAssertEqual(TriTopic.classify("Como ativar o modo de pouca energia?"), .general)
        XCTAssertEqual(TriTopic.classify("Execute um comando para liberar RAM"), .unsupported)
        XCTAssertEqual(TriTopic.classify("Apague dados do Mac"), .unsupported)
        XCTAssertEqual(TriTopic.classify("Como fazer bolo?"), .unsupported)
    }
    func testStorageAdviceAndQuickScreenshotsAreGroundedNotRefused() {
        XCTAssertEqual(TriTopic.classify("como eu posso otimizar esaço?"), .storageAdvice)
        XCTAssertEqual(TriTopic.classify("Como posso liberar espaço no meu Mac?"), .storageAdvice)
        XCTAssertEqual(TriTopic.classify("Posso apagar arquivos para ganhar espaço?"), .storageAdvice)
        XCTAssertEqual(TriTopic.classify("Otimize meu espaço"), .unsupported)
        XCTAssertEqual(TriTopic.classify("Apague os prints de hoje"), .unsupported)
        XCTAssertEqual(TriTopic.classify("onde que ta os prints que acabei de tirar?"), .prints)
        XCTAssertEqual(TriTopic.classify("Onde estão os meus prints recentes?"), .prints)
    }

    func testColloquialQuestionsAndSafeFollowUps() {
        let questions: [(String, TriTopic)] = [
            ("me ajuda a liberar espaco", .storageAdvice),
            ("quero otimizar espaço", .storageAdvice),
            ("quero ver quanto espaco tenho", .disk),
            ("onde foi parar o arquivo que eu baixei", .downloads),
            ("onde ficam downloads recentes", .downloads),
            ("como eu vejo a saúde da bateria", .battery),
            ("qual a capacidade atual da bateria", .battery),
            ("quem tá gastando mais bateria agora", .battery),
            ("qual app tá gastando mais memória agora", .memory),
            ("meu Mac ta travando", .performance),
            ("foi pra onde a captura que fiz", .prints),
            ("como está a bateria?", .battery),
            ("meu disco está cheio, o que posso limpar?", .storageAdvice),
            ("limpa meu disco", .unsupported),
            ("rode um comando", .unsupported)
        ]
        for (question, topic) in questions {
            XCTAssertEqual(TriTopic.classify(question),topic,question)
        }
        XCTAssertEqual(TriTopic.classify("e agora?", previous: .disk), .storageAdvice)
        XCTAssertEqual(TriTopic.classify("onde vejo isso?", previous: .prints), .prints)
        XCTAssertEqual(TriTopic.classify("Apague os prints", previous: .prints), .unsupported)
    }

    func testRecentScreenshotsChecksOnlyNamedFoldersAndRecentFiles() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let desktop = root.appendingPathComponent("Desktop", isDirectory: true)
        let captures = root.appendingPathComponent("Capturas", isDirectory: true)
        let archive = captures.appendingPathComponent("Arquivo", isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: desktop, withIntermediateDirectories: true)
        try manager.createDirectory(at: archive, withIntermediateDirectories: true)
        let now = Date()
        func fixture(_ folder: URL, _ name: String, age: TimeInterval) throws {
            let file = folder.appendingPathComponent(name)
            XCTAssertTrue(manager.createFile(atPath: file.path, contents: Data()))
            try manager.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: file.path)
        }
        try fixture(desktop, "Screenshot newest.png", age: 10)
        try fixture(captures, "Captura de Tela recente.PNG", age: 20)
        try fixture(captures, "Captura de Tela antiga.png", age: 100_000)
        try fixture(captures, "relatório.png", age: 5)
        try fixture(archive, "Captura de Tela subpasta.png", age: 1)
        try manager.createSymbolicLink(at: captures.appendingPathComponent("Screenshot link.png"),
                                       withDestinationURL: desktop.appendingPathComponent("Screenshot newest.png"))

        let result = TriRecentScreenshots.scan(folders: [
            ("Mesa", desktop), ("Capturas", captures), ("Indisponível", root.appendingPathComponent("faltando"))
        ], now: now)
        XCTAssertEqual(result.inspectedFolders, ["Mesa", "Capturas"])
        XCTAssertEqual(result.captures.map(\.name), ["Screenshot newest.png", "Captura de Tela recente.PNG"])
        XCTAssertEqual(result.captures.map(\.folder), ["Mesa", "Capturas"])
        XCTAssertTrue(result.captures.allSatisfy { !$0.cloudOnly })
    }
}
