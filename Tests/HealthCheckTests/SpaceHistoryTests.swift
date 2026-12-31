@testable import HealthCheck
import XCTest

final class SpaceHistoryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let gb: Int64 = 1_000_000_000
    private func snapshot(hoursAgo: Double, free: Int64 = 50, swap: Int64 = 0, _ sizes: [String: Int64] = [:], unread: [String] = [], capacity: Int64 = 500) -> SpaceSnapshot {
        SpaceSnapshot(date: now.addingTimeInterval(-hoursAgo * 3600), capacity: capacity * gb, free: free * gb, swap: swap * gb,
                      sizes: sizes.mapValues { $0 * gb }, unread: unread)
    }

    func testSaysWhatGrewWhatShrankAndWhatItDoesNotKnow() throws {
        let change = try XCTUnwrap(SpaceChange(from: snapshot(hoursAgo: 24, free: 50, swap: 1, ["/a/Docker": 20, "/a/Fotos": 10, "/a/Igual": 5]),
                                               to: snapshot(hoursAgo: 0, free: 30, swap: 5, ["/a/Docker": 32, "/a/Fotos": 7, "/a/Igual": 5])))
        XCTAssertEqual(change.freeDelta, -20 * gb)
        XCTAssertEqual(change.items.map(\.delta), [12 * gb, 4 * gb, -3 * gb])
        XCTAssertEqual(change.elsewhere, 7 * gb) // 20 used more, 13 explained
        XCTAssertTrue(change.lines[0].hasPrefix("20 GB a menos de espaço livre desde"))
    }

    func testAFolderThatWasNotReadIsNeverShownAsChange() throws {
        let failedNow = try XCTUnwrap(SpaceChange(from: snapshot(hoursAgo: 24, ["/s/App": 9, "/d": 4]), to: snapshot(hoursAgo: 0, [:], unread: ["/s", "/d"])))
        XCTAssertTrue(failedNow.items.isEmpty)
        let failedBefore = try XCTUnwrap(SpaceChange(from: snapshot(hoursAgo: 24, [:], unread: ["/s"]), to: snapshot(hoursAgo: 0, ["/s/App": 9])))
        XCTAssertTrue(failedBefore.items.isEmpty)
    }

    func testDeletedAndNewFoldersCount() throws {
        let change = try XCTUnwrap(SpaceChange(from: snapshot(hoursAgo: 24, ["/velha": 6]), to: snapshot(hoursAgo: 0, ["/nova": 8])))
        XCTAssertEqual(change.items.map(\.delta), [8 * gb, -6 * gb])
    }

    func testAnotherDiskIsNotCompared() {
        XCTAssertNil(SpaceChange(from: snapshot(hoursAgo: 24, capacity: 250), to: snapshot(hoursAgo: 0)))
    }

    func testBaselineIsTheLatestOldEnough() {
        let all = [snapshot(hoursAgo: 72), snapshot(hoursAgo: 23), snapshot(hoursAgo: 3), snapshot(hoursAgo: 0)]
        XCTAssertEqual(SpaceHistory.baseline(all, span: .day, now: now)?.date, all[1].date)
        XCTAssertNil(SpaceHistory.baseline(all, span: .week, now: now))
        XCTAssertEqual(SpaceHistory.baseline(Array(all.suffix(2)), span: .day, now: now)?.date, all[2].date)
        XCTAssertNil(SpaceHistory.baseline([snapshot(hoursAgo: 1), snapshot(hoursAgo: 0)], span: .day, now: now))
    }

    func testKeepsHourlyForADayAndDailyForAMonth() {
        let all = stride(from: 40.0 * 24, through: 0, by: -0.5).map { snapshot(hoursAgo: $0) }
        let kept = SpaceHistory.pruned(all, now: now)
        XCTAssertLessThanOrEqual(kept.count, 65)
        XCTAssertEqual(kept.last?.date, now)
        XCTAssertLessThanOrEqual(now.timeIntervalSince(kept[0].date), 31 * 86_400)
        XCTAssertNotNil(SpaceHistory.baseline(kept, span: .week, now: now))
    }

    @MainActor func testSurvivesReopeningAndADamagedFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        SpaceHistory(file: file).record(snapshot(hoursAgo: 0, ["/a": 1]), readOnly: false)
        XCTAssertEqual(SpaceHistory(file: file).snapshots.count, 1)
        try Data("{".utf8).write(to: file)
        XCTAssertTrue(SpaceHistory(file: file).snapshots.isEmpty)
    }

    func testDocUnderstandsTheQuestion() {
        for q in ["o que mudou no meu disco?", "o que cresceu desde ontem", "sumiu espaço do meu disco"] {
            XCTAssertTrue(DocTopic.asksWhatChanged(q), q)
            XCTAssertEqual(TriTopic.classify(q), .changes, q)
        }
        XCTAssertEqual(DocTopic.verdict(["conclusoes_do_healthcheck": ["1. DISCO: ATENÇÃO", "2. MUDANÇA: 9 GB a menos"]], question: "o que mudou no disco?"), "MUDANÇA: 9 GB a menos")
    }
}
