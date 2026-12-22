import XCTest
@testable import HealthCheck

final class GlossaryTests: XCTestCase {
    func testTermsAreUniqueAndComplete() {
        let names = Glossary.terms.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
        for term in Glossary.terms {
            XCTAssertFalse(term.meaning.isEmpty, term.name)
            XCTAssertFalse(term.inPractice.isEmpty, term.name)
        }
        for topic in Glossary.Topic.allCases {
            XCTAssertTrue(Glossary.terms.contains { $0.topic == topic }, topic.rawValue)
        }
    }

    func testSearchIgnoresAccentsAndCase() {
        XCTAssertTrue(Glossary.search("PRESSAO").contains { $0.name == "Pressão de memória" })
        XCTAssertTrue(Glossary.search("swap").contains { $0.name == "Swap" })
        XCTAssertEqual(Glossary.search("  ").count, Glossary.terms.count)
        XCTAssertTrue(Glossary.search("xyzzy").isEmpty)
    }

    func testWordsShownOnScreensAreExplained() {
        for word in ["swap", "cache", "kernel_task", "Docker", "Spotlight", "ciclo", "Dados do Sistema", "Nota de saúde"] {
            XCTAssertFalse(Glossary.search(word).isEmpty, word)
        }
    }
}

final class FeedbackAndHelpTests: XCTestCase {
    func testFeedbackLinkCarriesVersionAndTemplate() throws {
        let url = try XCTUnwrap(Feedback.url(version: "0.11.0", system: "26.2", model: "Mac15,6"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let body = items.first { $0.name == "body" }?.value ?? ""
        XCTAssertTrue(body.contains("HealthCheck 0.11.0 · macOS 26.2 · Mac15,6"))
        XCTAssertTrue(body.contains("O que aconteceu?"))
        XCTAssertEqual(items.first { $0.name == "labels" }?.value, "feedback")
    }

    func testEveryScreenExplainsItself() {
        for pane in Pane.allCases { XCTAssertFalse(pane.purpose.isEmpty, pane.rawValue) }
    }
}
