import XCTest
@testable import Pulso

final class StartupInventoryTests: XCTestCase {
    func testBackgroundInventoryIsScopedAndNeverAssumesObservedAppStarts() throws {
        let input = """
         Records for UID -2 : SHARED
         #1:
         Name: Backup
         Type: legacy daemon (0x10010)
         Disposition: [enabled, allowed, notified] (0xb)
         Identifier: com.example.backup
         Records for UID 502 : OTHER
         #1:
         Name: Private item
         Type: login item (0x4)
         Disposition: [enabled, allowed, notified] (0xb)
         Identifier: com.example.hidden
         Records for UID 501 : ACTIVE
         #1:
         Name: Discovered app
         Type: app (0x2)
         Disposition: [disabled, allowed, not notified] (0x2)
         Identifier: com.example.discovery
         #2:
         Name: Login app
         Type: app (0x2)
         Disposition: [enabled, allowed, notified] (0xb)
         Identifier: com.example.start
         #3:
         Name: Sync helper
         Type: login item (0x4)
         Disposition: [enabled, disallowed, notified] (0xb)
         Identifier: com.example.sync
         #4:
         Name: Unknown state
         Type: legacy agent (0x10008)
         Disposition: [unexpected] (0x0)
         Identifier: com.example.service
        """
        let found = try XCTUnwrap(StartupControl.parseBackgroundRegistrations(input, uid: 501))
        XCTAssertEqual(found.map(\.name), ["Backup", "Login app", "Sync helper", "Unknown state"])
        XCTAssertTrue(found[0].shared)
        XCTAssertEqual(found[1].kind, .mainApp)
        XCTAssertEqual(found[2].status, .notAllowed)
        XCTAssertEqual(found[3].status, .unknown)
    }

    func testBackgroundInventoryDoesNotPretendAnUnrecognizedReadIsEmpty() {
        XCTAssertNil(StartupControl.parseBackgroundRegistrations("not diagnostic output", uid: 501))
    }
}
