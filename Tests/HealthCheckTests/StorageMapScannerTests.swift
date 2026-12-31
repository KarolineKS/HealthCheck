import XCTest
@testable import HealthCheck

final class StorageMapScannerTests: XCTestCase {
    func testRanksMeasuredBranchesAndSkipsHiddenAndSymlinkedFiles() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = temp.appendingPathComponent("Scope")
        let folder = root.appendingPathComponent("Maior")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        try Data(repeating: 0x7e, count: 131072).write(to: folder.appendingPathComponent("foto.png"))
        try Data(repeating: 0x55, count: 4096).write(to: root.appendingPathComponent("pequeno.png"))
        let outside = temp.appendingPathComponent("externo")
        try Data(repeating: 0x44, count: 524288).write(to: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("atalho"), withDestinationURL: outside)
        try Data(repeating: 0x33, count: 524288).write(to: root.appendingPathComponent(".oculto"))

        let target = StorageMapScanner.Target(id: "Scope", title: "Scope", icon: "folder", url: root)
        let row = try XCTUnwrap(StorageMapScanner.scan([target], secondsPerFolder: 5).first)
        XCTAssertFalse(row.unavailable)
        XCTAssertEqual(row.files, 2)
        XCTAssertEqual(row.branches.map { $0.url.lastPathComponent }, ["Maior", "pequeno.png"])
        XCTAssertEqual(row.branches.map(\.bytes).reduce(0, +), row.bytes)
        XCTAssertEqual(row.skipped, 1)
    }

    func testBoundedAndMissingFoldersDontPassAsComplete() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        try Data([9]).write(to: temp.appendingPathComponent("arquivo"))
        let visible = StorageMapScanner.Target(id: "a", title: "A", icon: "", url: temp)
        let absent = StorageMapScanner.Target(id: "b", title: "B", icon: "", url: temp.appendingPathComponent("absent"))
        let rows = try StorageMapScanner.scan([visible, absent], entryLimit: 0)
        XCTAssertTrue(rows.first(where: { $0.id == "a" })?.truncated == true)
        XCTAssertTrue(rows.first(where: { $0.id == "b" })?.unavailable == true)
    }
}
