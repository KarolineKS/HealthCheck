import XCTest
@testable import HealthCheck

final class AppUpdaterTests: XCTestCase {
    private var distributed: [String: Any] {
        get throws {
            let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../distribution/Info.plist").standardizedFileURL
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
            return try XCTUnwrap(plist as? [String: Any])
        }
    }

    func testDistributedAppUpdatesFromASignedSecureFeed() throws {
        let info = try distributed
        XCTAssertTrue(AppUpdater.isConfigured(info))
        XCTAssertEqual(URL(string: try XCTUnwrap(info["SUFeedURL"] as? String))?.scheme, "https")
        XCTAssertEqual(info["SURequireSignedFeed"] as? Bool, true)
        XCTAssertEqual(info["SUVerifyUpdateBeforeExtraction"] as? Bool, true)
    }

    func testUpdaterStaysOffWithoutAddressOrValidKey() throws {
        XCTAssertFalse(AppUpdater.isConfigured(nil))
        var info = try distributed
        info["SUPublicEDKey"] = "não é uma chave"
        XCTAssertFalse(AppUpdater.isConfigured(info))
        info = try distributed
        info["SUFeedURL"] = nil
        XCTAssertFalse(AppUpdater.isConfigured(info))
    }
}
