import Foundation
import IOKit.ps
import XCTest
@testable import HealthCheck

final class BatteryReaderTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_000)

    private func description(source: String = kIOPSBatteryPowerValue, charging: Bool = false,
                             charge: Int = 82, current: Int = -1_569) -> [String: Any] {
        [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: true, kIOPSPowerSourceStateKey: source,
         kIOPSIsChargingKey: charging, kIOPSCurrentCapacityKey: charge, kIOPSMaxCapacityKey: 100,
         kIOPSCurrentKey: current, kIOPSTimeToEmptyKey: 173, kIOPSTimeToFullChargeKey: 25,
         kIOPSBatteryHealthKey: "Good"]
    }

    func testBatteryPowerUsesVoltageAndSignedCurrent() throws {
        let reading = try XCTUnwrap(BatteryReader.parse(description(), fallbackVoltage: { 12_197 }))
        XCTAssertEqual(reading.source, .battery)
        XCTAssertEqual(reading.charge, 82)
        XCTAssertEqual(reading.minutes, 173)
        XCTAssertEqual(try XCTUnwrap(reading.dischargeWatts), 19.137093, accuracy: 0.001)
        XCTAssertNil(BatteryReader.parse(description())?.dischargeWatts)
        XCTAssertNil(BatteryReader.parse(description(current: 1_000), fallbackVoltage: { 12_197 })?.dischargeWatts)
        XCTAssertNil(BatteryReader.parse(description(charge: 999))?.charge)
    }

    func testChargingAndExternalPowerAreNotReportedAsDischarge() throws {
        let charging = try XCTUnwrap(BatteryReader.parse(description(source: kIOPSACPowerValue, charging: true)))
        XCTAssertEqual(charging.minutes, 25)
        XCTAssertNil(charging.dischargeWatts)
        let external = try XCTUnwrap(BatteryReader.parse(description(source: kIOPSACPowerValue)))
        XCTAssertNil(external.minutes)
        XCTAssertNil(external.dischargeWatts)
        XCTAssertNil(BatteryReader.parse([kIOPSTypeKey: "UPS"]))
    }

    func testHistoryResetsDischargeAcrossExternalPowerAndSleepGap() throws {
        var history = BatteryHistory()
        history.record(BatteryReader.parse(description(), fallbackVoltage: { 12_200 }), at: date)
        history.record(BatteryReader.parse(description(charge: 81), fallbackVoltage: { 12_200 }), at: date + 10)
        XCTAssertEqual(history.pointsUsed(current: 81), 1)
        XCTAssertEqual(history.watts.count, 2)
        history.record(BatteryReader.parse(description(source: kIOPSACPowerValue)), at: date + 20)
        XCTAssertTrue(history.watts.isEmpty)
        XCTAssertNil(history.pointsUsed(current: 81))
        history.record(BatteryReader.parse(description(), fallbackVoltage: { 12_200 }), at: date + 60)
        XCTAssertEqual(history.percentage.count, 1)
        XCTAssertEqual(history.watts.count, 1)
    }
}
