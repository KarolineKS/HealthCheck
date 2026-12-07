import XCTest
@testable import Pulso

final class DocRuntimeTests: XCTestCase {
    func testProjectRootIsTheCheckout() {
        XCTAssertTrue(FileManager.default.fileExists(atPath: DocRuntime.projectRoot.appendingPathComponent("Package.swift").path))
    }

    func testOverrideComesFirstThenSupportThenProject() {
        let list = DocRuntime.candidates(environment: ["HEALTHCHECK_DOC_DIR": "/tmp/doc"])
        XCTAssertEqual(list.map(\.path), ["/tmp/doc", DocRuntime.supportDirectory.path,
                                          DocRuntime.projectRoot.appendingPathComponent(".mlx").path])
        XCTAssertEqual(DocRuntime.candidates(environment: [:]).count, 2)
    }

    func testFallsBackToSupportFolderWhenNothingIsInstalled() {
        let missing = "/tmp/healthcheck-sem-doc-\(UUID().uuidString)"
        let base = DocRuntime.base(environment: ["HEALTHCHECK_DOC_DIR": missing])
        XCTAssertNotEqual(base.path, missing)
    }

    func testScriptsResolveFromSource() {
        XCTAssertNotNil(DocRuntime.script("tri_server"))
        XCTAssertNotNil(DocRuntime.script("tri_general"))
        XCTAssertNil(DocRuntime.script("nao_existe"))
    }
}
