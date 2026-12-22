import XCTest
@testable import HealthCheck

final class RecentProcessCPUTests: XCTestCase {
    func testSustainedUseAndTransientSpikeAreDifferent() {
        let sustained = points([80, 90, 100, 105, 110])
        let transient = points([0, 0, 100, 0, 0])
        XCTAssertTrue(RecentProcessCPU.heldHigh(sustained))
        XCTAssertFalse(RecentProcessCPU.heldHigh(transient))
        XCTAssertEqual(RecentProcessCPU.average(transient), 25)
    }

    func testIgnoresInsufficientAndInterruptedReadings() {
        XCTAssertNil(RecentProcessCPU.average(points([100, 100, 100, 100])))
        let points = [0.0, 2.5, 10, 12.5].map { RecentProcessCPU.Point(time: $0, percent: 100) }
        XCTAssertNil(RecentProcessCPU.average(points))
        XCTAssertFalse(RecentProcessCPU.heldHigh(points))
    }

    private func points(_ values: [Double]) -> [RecentProcessCPU.Point] {
        values.enumerated().map { .init(time: Double($0.offset) * 2.5, percent: $0.element) }
    }
}
