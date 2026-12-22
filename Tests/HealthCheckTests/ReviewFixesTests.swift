import Darwin
import XCTest
@testable import HealthCheck

/// Rules fixed in the review before the public release: Trash, metrics and safety.
final class ReviewFixesTests: XCTestCase {
    private func result(_ status: Int32, _ out: String = "", _ err: String = "", timedOut: Bool = false) -> ShellResult {
        ShellResult(status: status, stdout: out, stderr: err, timedOut: timedOut)
    }
    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Trash

    func testTrashOutcomeTellsTheTruth() {
        XCTAssertEqual(TrashEmptier.parse(result(0, "5\t0\n")), .emptied(5))
        XCTAssertEqual(TrashEmptier.parse(result(0, "0\t0\n")), .alreadyEmpty)
        XCTAssertEqual(TrashEmptier.parse(result(0, "5\t2\n")), .partial(remaining: 2))
        XCTAssertEqual(TrashEmptier.parse(result(1, "", "execution error: Not authorized to send Apple events to Finder. (-1743)")), .denied)
        XCTAssertEqual(TrashEmptier.parse(result(1, "", "execution error: User canceled. (-128)")), .cancelled)
        XCTAssertFalse(TrashEmptier.parse(result(-2, timedOut: true)).isEmpty)
        XCTAssertFalse(TrashEmptier.parse(result(0, "")).isEmpty)
    }

    func testUnreadableTrashIsUnknownNotEmpty() throws {
        let folder = try temporary()
        defer { chmod(folder.path, 0o700); try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(TrashEmptier.size(of: folder), 0)
        chmod(folder.path, 0)
        XCTAssertNil(TrashEmptier.size(of: folder))
    }

    // MARK: Undo history

    func testDamagedHistoryKeepsGoodRecordsAndTheOriginal() throws {
        let folder = try temporary(); defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("historico-limpeza.json")
        let good = TrashRecord(id: UUID(), original: "/a", trashed: "/b", size: 1, date: Date(), restored: false)
        try TrashHistoryFile.save([good], to: url)
        XCTAssertFalse(TrashHistoryFile.load(url).damaged)
        var text = try String(contentsOf: url, encoding: .utf8)
        text.insert(contentsOf: ",{\"id\":3}", at: text.index(before: text.endIndex))
        try text.write(to: url, atomically: true, encoding: .utf8)
        let loaded = TrashHistoryFile.load(url)
        XCTAssertTrue(loaded.damaged)
        XCTAssertEqual(loaded.records.map(\.id), [good.id])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("ilegivel") }.count, 1)
    }

    func testRestoreOnlyTheSameFile() throws {
        let folder = try temporary(); defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("x"), other = folder.appendingPathComponent("y")
        try Data("1".utf8).write(to: file)
        let identity = try XCTUnwrap(ItemIdentity(path: file.path))
        func record(_ i: ItemIdentity?) -> TrashRecord {
            TrashRecord(id: UUID(), original: "/o", trashed: file.path, size: 1, date: Date(), restored: false, volume: i?.volume, inode: i?.inode)
        }
        XCTAssertEqual(record(identity).restoreCheck, .ready)
        XCTAssertEqual(record(nil).restoreCheck, .unverified)
        try Data("2".utf8).write(to: other)
        XCTAssertEqual(rename(other.path, file.path), 0)
        XCTAssertEqual(record(identity).restoreCheck, .otherItem)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(record(identity).restoreCheck, .gone)
    }

    // MARK: Metrics

    func testDiskRuleIsAboutRealSpace() {
        XCTAssertEqual(AttentionRules.diskLevel(capacity: 4_000_000_000_000, free: 150_000_000_000), .normal)
        XCTAssertEqual(AttentionRules.diskLevel(capacity: 494_000_000_000, free: 45_000_000_000), .normal)
        XCTAssertEqual(AttentionRules.diskLevel(capacity: 494_000_000_000, free: 12_000_000_000), .low)
    }

    func testSleepLossCountsOnlyUnpluggedTime() throws {
        func line(_ time: String, _ event: String, _ text: String) -> String {
            "2026-12-22 \(time):00 -0300 " + event.padding(toLength: 20, withPad: " ", startingAt: 0) + "\t" + text
        }
        let log = [
            line("00:00", "Sleep", "Entering Sleep state due to 'Clamshell Sleep' Using AC (Charge:80%)"),
            line("02:00", "DarkWake", "DarkWake from Deep Idle : due to wifibt Using BATT (Charge:80%)"),
            line("02:01", "Sleep", "Entering Sleep state due to 'Maintenance Sleep' Using Batt (Charge:80%)"),
            line("06:01", "Wake", "Wake from Deep Idle : due to lid Using BATT (Charge:76%)"),
            line("07:00", "Sleep", "Entering Sleep state due to 'Clamshell Sleep' Using Batt (Charge:60%)"),
            line("08:00", "Wake", "Wake from Deep Idle : due to lid Using AC (Charge:90%)"),
        ].joined(separator: "\n")
        let since = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-21T00:00:00Z"))
        let parsed = SleepReport.parseLog(log, since: since)
        XCTAssertEqual(parsed.drop, 4)
        XCTAssertEqual(parsed.hours, 4 + 1.0 / 60, accuracy: 0.001)
        XCTAssertEqual(parsed.wakes.filter(\.dark).count, 1)
        XCTAssertEqual(parsed.wakes.filter { !$0.dark }.count, 2)
        XCTAssertNil(SleepReport(sleepDrop: 3, sleptHours: 0.5).dropPerNight)
        XCTAssertEqual(try XCTUnwrap(SleepReport(sleepDrop: 4, sleptHours: 4).dropPerNight), 8, accuracy: 0.001)
    }

    func testNetworkCountersWrapPerInterface() {
        typealias C = NetworkReader.Counters
        let before = ["en0": C(received: .max - 99, sent: 100), "en1": C(received: 5, sent: 5)]
        let rate = NetworkReader.rate(from: before, to: ["en0": C(received: 100, sent: 300), "en1": C(received: 5, sent: 5), "en9": C(received: 9999, sent: 9)], seconds: 2)
        XCTAssertEqual(rate.download, 100, accuracy: 0.001)
        XCTAssertEqual(rate.upload, 100, accuracy: 0.001)
        XCTAssertEqual(NetworkReader.rate(from: ["en0": C(received: 500, sent: 0)], to: ["en0": C(received: 0, sent: 0)], seconds: 1).download, 0)
    }

    func testFirstCPUSampleIsNotAReading() {
        XCTAssertFalse(CPUReader().read().valid)
    }

    func testHeatIsNeverCalledColdAt93() {
        let hot = TriFacts.heatText(chip: 93, hasFans: true, fansIdle: true)
        XCTAssertFalse(hot.contains("frio") || hot.contains("ventoinha"))
        XCTAssertFalse(TriFacts.heatText(chip: 50, hasFans: false, fansIdle: true).contains("ventoinha"))
    }

    func testZeroIsANumber() {
        XCTAssertTrue(Fmt.disk(0).hasPrefix("0"))
        XCTAssertTrue(Fmt.memory(UInt64(0)).hasPrefix("0"))
    }

    func testProcessesOfTheSystemAreListedButCannotBeClosed() throws {
        let list = ProcessSampler().sample(apps: [:])
        let launchd = try XCTUnwrap(list.first { $0.pid == 1 })
        XCTAssertEqual(launchd.uid, 0)
        XCTAssertGreaterThan(launchd.memory, 0)
        XCTAssertFalse(launchd.canQuit)
        XCTAssertFalse(try XCTUnwrap(list.first { $0.pid == getpid() }).canQuit)
    }

    // MARK: Safety

    func testAppNamesMatchWhole() {
        XCTAssertFalse(AppMatch.matches("Code", names: ["Xcode"]))
        XCTAssertFalse(AppMatch.matches("", names: ["Arc", nil]))
        XCTAssertTrue(AppMatch.matches("whatsapp", names: ["\u{200E}WhatsApp"]))
        XCTAssertTrue(AppMatch.matches("Pre\u{0301}via", names: ["Prévia.app"]))
    }

    func testReadOnlyModes() {
        XCTAssertTrue(AppMode.isReadOnly(["HealthCheck", "--mcp"]))
        XCTAssertFalse(AppMode.isReadOnly(["HealthCheck"]))
    }

    func testBlockerGetsTheNamePeopleKnow() {
        XCTAssertEqual(SleepReport.appName(inPath: "/Applications/Antigravity IDE.app/Contents/MacOS/Electron"), "Antigravity IDE")
        XCTAssertEqual(SleepReport.appName(inPath: "/Applications/Arc.app/Contents/Frameworks/Browser Helper.app/Contents/MacOS/Browser Helper"), "Arc")
        XCTAssertNil(SleepReport.appName(inPath: "/usr/bin/caffeinate"))
    }
}
