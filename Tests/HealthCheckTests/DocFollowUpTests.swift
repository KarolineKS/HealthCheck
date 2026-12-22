@testable import HealthCheck
import XCTest

final class DocFollowUpTests: XCTestCase {
    private let gb: Int64 = 1_000_000_000
    private func step(_ action: TriAction, free: Int64 = 0, used: Int64 = 0) -> DocFollowUp {
        DocFollowUp(action: action, before: .init(diskFree: free, memoryUsed: used, pressure: .warning), date: Date())
    }

    func testTellsHowMuchWasFreedAndWhatComesNext() {
        let report = step(.emptyTrash, free: 5 * gb).diskReport(after: .init(diskFree: 13 * gb), level: .low)
        XCTAssertTrue(report.text.contains("liberou 8 GB"), report.text)
        XCTAssertEqual(report.next, .scanCleanup)
        XCTAssertNil(step(.emptyTrash, free: 5 * gb).diskReport(after: .init(diskFree: 90 * gb), level: .normal).next)
    }

    func testNeverClaimsAGainThatDidNotHappen() {
        let same = step(.emptyTrash, free: 5 * gb).diskReport(after: .init(diskFree: 5 * gb + 1000), level: .low)
        XCTAssertTrue(same.text.contains("não mudou"), same.text)
        let less = step(.emptyTrash, free: 5 * gb).diskReport(after: .init(diskFree: 4 * gb), level: .critical)
        XCTAssertTrue(less.text.contains("diminuiu 1 GB"), less.text)
        XCTAssertFalse(same.text.contains("liberou") || less.text.contains("liberou"))
    }

    func testAnAppStillOpenIsNotReportedAsClosed() {
        let open = step(.quitApp("Arc"), used: 15 * gb).memoryReport(after: .init(memoryUsed: 8 * gb), closed: false)
        XCTAssertTrue(open.text.contains("ainda está aberto"))
        let closed = step(.quitApp("Arc"), used: 15 * gb).memoryReport(after: .init(memoryUsed: 8 * gb, pressure: .normal), closed: true)
        XCTAssertTrue(closed.text.contains("fechou e liberou"), closed.text)
        XCTAssertNil(closed.next)
    }

    func testDoesNotRepeatTheSameSuggestion() {
        XCTAssertEqual(step(.scanCleanup).diskReport(after: .init(), level: .low).next, .openPane("spaceCheck"))
    }

    func testOnlyMeasuresActionsThatChangeSomething() {
        XCTAssertNil(DocFollowUp.metric(for: .settings("battery")))
        XCTAssertNil(DocFollowUp.metric(for: .openPane("temperature")))
        XCTAssertTrue(DocFollowUp.happensElsewhere(.scanCleanup))
        XCTAssertFalse(DocFollowUp.happensElsewhere(.emptyTrash))
    }
}
