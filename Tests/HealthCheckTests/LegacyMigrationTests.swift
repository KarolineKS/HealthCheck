@testable import HealthCheck
import XCTest

final class LegacyMigrationTests: XCTestCase {
    private var support: URL!
    private var defaults: UserDefaults!
    private let suite = "healthcheck.testes.migracao"

    override func setUpWithError() throws {
        support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: support.appendingPathComponent("Pulso"), withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: support)
    }

    private func write(_ text: String, _ path: String) throws {
        let url = support.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func read(_ path: String) -> String? { try? String(contentsOf: support.appendingPathComponent(path), encoding: .utf8) }

    func testBringsHistoryAndPreferencesAndKeepsTheOldFiles() throws {
        try write("antigo", "Pulso/historico-limpeza.json")
        LegacyMigration(support: support, oldPreferences: ["triAlerts": false, "pulsoDisabledLoginApps": ["/Applications/A.app"]], defaults: defaults).run()
        XCTAssertEqual(read("HealthCheck/historico-limpeza.json"), "antigo")
        XCTAssertEqual(read("Pulso/historico-limpeza.json"), "antigo")
        XCTAssertEqual(defaults.object(forKey: "triAlerts") as? Bool, false)
        XCTAssertEqual(defaults.stringArray(forKey: "healthCheckDisabledLoginApps"), ["/Applications/A.app"])
    }

    func testNeverReplacesWhatIsAlreadyThere() throws {
        try write("antigo", "Pulso/historico.json")
        try write("novo", "HealthCheck/historico.json")
        defaults.set(true, forKey: "triAlerts")
        LegacyMigration(support: support, oldPreferences: ["triAlerts": false], defaults: defaults).run()
        XCTAssertEqual(read("HealthCheck/historico.json"), "novo")
        XCTAssertTrue(defaults.bool(forKey: "triAlerts"))
    }

    func testRunsOnlyOnce() throws {
        let migration = LegacyMigration(support: support, oldPreferences: [:], defaults: defaults)
        migration.run()
        try write("antigo", "Pulso/historico.json")
        migration.run()
        XCTAssertNil(read("HealthCheck/historico.json"))
    }
}
