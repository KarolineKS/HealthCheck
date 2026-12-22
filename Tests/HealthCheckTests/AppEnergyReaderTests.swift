import XCTest
@testable import HealthCheck

final class AppEnergyReaderTests: XCTestCase {
    func testCounterDeltaIsAveragedInWatts() throws {
        let value = try XCTUnwrap(counter(time: 15, energy: 2_250_000_000)
            .power(after: counter(time: 10, energy: 1_000_000_000)))
        XCTAssertEqual(value, 0.25, accuracy: 0.0001)
    }

    func testDiscontinuityAndUnavailableAreNotZeroPower() {
        let previous = counter(time: 10, energy: 1_000)
        XCTAssertNil(counter(time: 15, energy: 1_000).power(after: previous))
        XCTAssertNil(counter(time: 15, energy: 900).power(after: previous))
        XCTAssertNil(counter(time: 15, energy: 2_000, start: 2).power(after: previous))
        XCTAssertNil(counter(time: 15, energy: 2_000, uid: 502).power(after: previous))
        XCTAssertNil(counter(time: 40, energy: 2_000).power(after: previous))
        XCTAssertNil(counter(time: 15, energy: 2_000).power(after: counter(time: 10, energy: 0)))
    }

    func testCoverageDistinguishesWaitingAndUnavailable() {
        let base = counter(time: 10, energy: 500)
        XCTAssertEqual(AppPowerReading(current: base, previous: nil), .waiting)
        XCTAssertEqual(AppPowerReading(current: nil, previous: base), .unavailable)
        XCTAssertEqual(AppPowerReading(current: counter(time: 15, energy: 500), previous: base), .unavailable)
        XCTAssertEqual(AppPowerReading(current: counter(time: 15, energy: 550, start: 42), previous: base), .waiting)
        XCTAssertEqual(AppPowerReading(current: counter(time: 40, energy: 550), previous: base), .waiting)
        XCTAssertEqual(AppPowerReading(current: counter(time: 15, energy: 500_000_500), previous: base), .measured(watts: 0.1))
    }

    private func counter(time: Double, energy: UInt64, start: Double = 1, uid: UInt32 = 501) -> AppEnergyCounter {
        .init(pid: 99, uid: uid, started: Date(timeIntervalSince1970: start), uptime: time, nanojoules: energy)
    }
}
