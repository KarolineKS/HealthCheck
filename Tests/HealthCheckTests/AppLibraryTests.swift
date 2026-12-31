import XCTest
@testable import HealthCheck

final class AppLibraryTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("applib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    private func makeApp(_ name: String, id: String, in folder: URL, appStore: Bool = false) throws -> URL {
        let app = folder.appendingPathComponent("\(name).app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": "1.2", "CFBundleName": name,
                                   "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        try Data(repeating: 7, count: 50_000).write(to: app.appendingPathComponent("MacOS/\(name)"))
        if appStore {
            try FileManager.default.createDirectory(at: app.appendingPathComponent("_MASReceipt"), withIntermediateDirectories: true)
            try Data([1]).write(to: app.appendingPathComponent("_MASReceipt/receipt"))
        }
        return app.deletingLastPathComponent()
    }

    func testScanFindsAppsAndVendorFolders() throws {
        let apps = root.appendingPathComponent("Applications")
        try makeApp("Editor", id: "com.exemplo.editor", in: apps)
        try makeApp("Loja", id: "com.exemplo.loja", in: apps, appStore: true)
        try makeApp("Suite", id: "com.exemplo.suite", in: apps.appendingPathComponent("Exemplo Suite"))
        let found = AppLibrary.scan(home: root, roots: [apps])
        XCTAssertEqual(found.map(\.name), ["Editor", "Loja", "Suite"])
        XCTAssertEqual(found.first?.version, "1.2")
        XCTAssertEqual(found.first(where: { $0.name == "Loja" })?.fromAppStore, true)
        XCTAssertEqual(found.first(where: { $0.name == "Editor" })?.fromAppStore, false)
    }

    func testDataLocationsAndUnsafeNames() throws {
        let support = root.appendingPathComponent("Library/Application Support")
        try FileManager.default.createDirectory(at: support.appendingPathComponent("com.exemplo.editor"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: support.appendingPathComponent("Editor"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Library/Preferences"), withIntermediateDirectories: true)
        try Data([1]).write(to: root.appendingPathComponent("Library/Preferences/com.exemplo.editor.plist"))
        let app = InstalledApp(url: root.appendingPathComponent("Editor.app"), name: "Editor", bundleID: "com.exemplo.editor",
                               version: nil, fromAppStore: false, lastUsed: nil)
        XCTAssertEqual(AppLibrary.dataLocations(for: app, home: root).map(\.lastPathComponent),
                       ["com.exemplo.editor", "com.exemplo.editor.plist", "Editor"])
        for bad in ["", "..", "Google", "a/b", ".escondido"] { XCTAssertFalse(AppLibrary.safeFolderName(bad), bad) }
        let tricky = InstalledApp(url: app.url, name: "../..", bundleID: "../../etc", version: nil, fromAppStore: false, lastUsed: nil)
        XCTAssertTrue(AppLibrary.dataLocations(for: tricky, home: root).isEmpty)
    }

    func testRarelyUsed() {
        let now = Date()
        func app(_ days: Double?) -> InstalledApp {
            InstalledApp(url: root, name: "x", bundleID: nil, version: nil, fromAppStore: false,
                         lastUsed: days.map { now.addingTimeInterval(-$0 * 86_400) })
        }
        XCTAssertTrue(app(200).rarelyUsed(now: now))
        XCTAssertFalse(app(10).rarelyUsed(now: now))
        XCTAssertFalse(app(nil).rarelyUsed(now: now))
    }

    func testBackupCopiesAppAndDataWithoutTouchingOriginals() async throws {
        let appURL = try makeApp("Editor", id: "com.exemplo.editor", in: root.appendingPathComponent("Applications"))
        let support = root.appendingPathComponent("Library/Application Support/com.exemplo.editor")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data("config".utf8).write(to: support.appendingPathComponent("settings.json"))
        let app = InstalledApp(url: appURL, name: "Editor", bundleID: "com.exemplo.editor", version: "1.2",
                               fromAppStore: false, lastUsed: nil)
        let destination = root.appendingPathComponent("Backups")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        let folder = try await AppBackup.run(app, to: destination, home: root)
        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("Editor.app/Contents/Info.plist").path))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Dados/Application Support/com.exemplo.editor/settings.json"),
                                  encoding: .utf8), "config")
        XCTAssertTrue(try String(contentsOf: folder.appendingPathComponent("LEIA-ME.txt"), encoding: .utf8).contains("Para restaurar"))
        XCTAssertTrue(folder.path.contains("HealthCheck Backups/Editor 1.2 – "))
        XCTAssertTrue(fm.fileExists(atPath: appURL.appendingPathComponent("Contents/Info.plist").path))
        XCTAssertTrue(fm.fileExists(atPath: support.appendingPathComponent("settings.json").path))
    }

    func testBackupRefusesDestinationInsideTheApp() async throws {
        let appURL = try makeApp("Editor", id: "com.exemplo.editor", in: root.appendingPathComponent("Applications"))
        let app = InstalledApp(url: appURL, name: "Editor", bundleID: "com.exemplo.editor", version: nil,
                               fromAppStore: false, lastUsed: nil)
        do {
            _ = try await AppBackup.run(app, to: appURL.appendingPathComponent("Contents"), home: root)
            XCTFail("deveria recusar")
        } catch AppBackup.Failure.insideSource {}
    }
}
