import XCTest
@testable import HealthCheck

final class BatteryTrendTests: XCTestCase {
    func testDischargeWindowUsesOnlyContinuousBatteryReadings() {
        let start = Date(timeIntervalSince1970: 1000)
        var history = BatteryHistory()
        func reading(_ charge: Double, _ source: BatterySource = .battery) -> BatteryReading {
            .init(charge: charge, source: source, isCharging: false, minutes: nil, dischargeWatts: nil, health: nil)
        }
        history.record(reading(95, .external), at: start)
        for i in 1...13 {
            history.record(reading(90 - Double(i)), at: start.addingTimeInterval(Double(i * 10)))
        }
        let now = start.addingTimeInterval(130)
        XCTAssertEqual(history.recentDischarge(at: now), .init(points: 12, minutes: 2))
        XCTAssertNil(history.recentDischarge(at: now.addingTimeInterval(31)))
        history.record(reading(77, .external), at: now.addingTimeInterval(10))
        XCTAssertNil(history.recentDischarge(at: now.addingTimeInterval(10)))
    }
}
