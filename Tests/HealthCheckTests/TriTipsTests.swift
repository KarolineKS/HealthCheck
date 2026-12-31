import XCTest
@testable import HealthCheck

final class TriTipsTests: XCTestCase {
    func testMissingOrTransientReadingsDontProduceClaims() {
        XCTAssertTrue(TriTips.observations(disk: .init(), memory: .warning, sustainedMemory: false,
                                          thermal: .fair, battery: nil).isEmpty)
        XCTAssertTrue(TriTips.observations(disk: .init(total: 100, free: 120), memory: .normal,
                                          sustainedMemory: true, thermal: .nominal, battery: nil).isEmpty)
    }

    func testShowsLocalSignalsInPriorityOrderAndUsesCapacityNotCharge() {
        let battery = BatteryReading(charge: 35, source: .battery, isCharging: false, minutes: nil,
                                     dischargeWatts: nil, health: nil, maximumCapacityPercent: 88, cycleCount: 618)
        let items = TriTips.observations(disk: .init(total: 500_000_000_000, free: 3_000_000_000),
                                         memory: .warning, sustainedMemory: true, thermal: .serious, battery: battery)
        XCTAssertEqual(items.map(\.id), [.thermal, .storage, .memory, .battery])
        XCTAssertTrue(items.last?.evidence.contains("88%") == true)
        XCTAssertFalse(items.last?.evidence.contains("35%") == true)
    }

    func testMemoryCriticalDoesNotWaitForTrend() {
        XCTAssertEqual(TriTips.observations(disk: .init(), memory: .critical, sustainedMemory: false,
                                          thermal: .nominal, battery: nil).map(\.id), [.memory])
    }
}
