import XCTest
@testable import HealthCheck

final class AppCacheAuditTests: XCTestCase {
    func testAcceptsOnlyCasePreservingBundleIdentifiers() {
        XCTAssertTrue(AppCacheAudit.validBundleID("com.apple.Safari"))
        for id in ["..", "com..Safari", "com/Fotos", "../com.example.app", "com.example.app/", "com.example:app", "Fotos", ".com.apple.Safari"] {
            XCTAssertFalse(AppCacheAudit.validBundleID(id), id)
        }
    }

    func testRejectsSymlinkedRootAndCacheDirectory() throws {
        try fixture { base in
            let folder = base.appendingPathComponent("Caches", isDirectory: true)
            let elsewhere = base.appendingPathComponent("Dados", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: false)
            let child = folder.appendingPathComponent("com.example.app")
            try FileManager.default.createSymbolicLink(at: child, withDestinationURL: elsewhere)
            XCTAssertNil(AppCacheAudit.cacheURL(root: folder, bundleID: "com.example.app"))
            XCTAssertNil(AppCacheAudit.cacheURL(root: folder, bundleID: "../Dados"))
            let fakeRoot = base.appendingPathComponent("cacheAlias")
            try FileManager.default.createSymbolicLink(at: fakeRoot, withDestinationURL: elsewhere)
            XCTAssertNil(AppCacheAudit.directoryStamp(fakeRoot))
        }
    }

    func testReadsOrdinaryTreeButRejectsEmbeddedLinks() throws {
        try fixture { base in
            let cache = base.appendingPathComponent("com.example.app")
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: false)
            let item = cache.appendingPathComponent("example.cache")
            try Data(repeating: 5, count: 16_384).write(to: item)
            XCTAssertEqual(AppCacheAudit.cacheURL(root: base, bundleID: "com.example.app")?.path, cache.path)
            XCTAssertGreaterThan(AppCacheAudit.measure(cache) ?? 0, 0)
            let outside = base.appendingPathComponent("unrelated")
            try Data([1]).write(to: outside)
            try FileManager.default.createSymbolicLink(at: cache.appendingPathComponent("external"), withDestinationURL: outside)
            XCTAssertNil(AppCacheAudit.measure(cache))
            XCTAssertEqual(try Data(contentsOf: outside), Data([1]))
        }
    }

    func testRunningHelpersAndIncompleteSnapshotBlockAction() {
        let app = URL(fileURLWithPath: "/Applications/Fotos.app")
        let snapshot = AppCacheAudit.RunningSnapshot(identifiers: [], paths: [app.path + "/Contents/Fotos Helper"], complete: true)
        XCTAssertEqual(snapshot.isInUse(bundleID: "com.example.Fotos", app: app), true)
        let incomplete = AppCacheAudit.RunningSnapshot(identifiers: [], paths: [], complete: false)
        XCTAssertNil(incomplete.isInUse(bundleID: "com.example.Fotos", app: app))
        let closed = AppCacheAudit.RunningSnapshot(identifiers: ["com.example.Unrelated"], paths: [], complete: true)
        XCTAssertEqual(closed.isInUse(bundleID: "com.example.Fotos", app: app), false)
    }

    private func fixture(_ run: (URL) throws -> Void) throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: base) }
        try run(base)
    }
}
