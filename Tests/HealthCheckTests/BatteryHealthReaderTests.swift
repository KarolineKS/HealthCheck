import Foundation
import XCTest
@testable import HealthCheck

final class BatteryHealthReaderTests: XCTestCase {
    func testReadsOnlyHealthSectionAndDistinguishesCharge() {
        let fixture = #"{"SPPowerDataType":[{"sppower_battery_charge_info":{"sppower_battery_state_of_charge":45},"sppower_battery_health_info":{"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"88%","sppower_battery_cycle_count":618}}]}"#
        let result = BatteryHealthReader.parse(Data(fixture.utf8))
        XCTAssertEqual(result?.condition, "Normal")
        XCTAssertEqual(result?.maximumCapacityPercent, 88)
        XCTAssertEqual(result?.cycleCount, 618)
    }

    func testPartialDataIsValidAndBadValuesAreNotGuessed() {
        let fixture = #"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_health":"Service Recommended","sppower_battery_health_maximum_capacity":101,"sppower_battery_cycle_count":"0"}}]}"#
        let result = BatteryHealthReader.parse(Data(fixture.utf8))
        XCTAssertEqual(result?.condition, "Manutenção recomendada")
        XCTAssertNil(result?.maximumCapacityPercent)
        XCTAssertEqual(result?.cycleCount, 0)
        XCTAssertNil(BatteryHealthReader.parse(Data(#"{"SPPowerDataType":[{"sppower_battery_charge_info":{"sppower_battery_state_of_charge":87}}]}"#.utf8)))
    }
}
