import XCTest
@testable import HealthCheck

final class SpaceCheckpointTests: XCTestCase {
    func testReportsIncreaseDecreaseAndSame() throws {
        let checkpoint = try XCTUnwrap(SpaceCheckpoint(capacity: 100, free: 15))
        XCTAssertEqual(checkpoint.difference(capacity: 100, free: 18), 3)
        XCTAssertEqual(checkpoint.difference(capacity: 100, free: 12), -3)
        XCTAssertEqual(checkpoint.difference(capacity: 100, free: 15), 0)
    }

    func testBadOrIncompatibleVolumesAreNotCompared() throws {
        XCTAssertNil(SpaceCheckpoint(capacity: 0, free: 0))
        XCTAssertNil(SpaceCheckpoint(capacity: 100, free: -1))
        let checkpoint = try XCTUnwrap(SpaceCheckpoint(capacity: 100, free: 15))
        XCTAssertNil(checkpoint.difference(capacity: 90, free: 15))
        XCTAssertNil(checkpoint.difference(capacity: 100, free: 115))
    }
}
