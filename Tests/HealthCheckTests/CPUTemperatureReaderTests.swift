import XCTest
@testable import HealthCheck

final class CPUTemperatureReaderTests: XCTestCase {
    private func bytes(_ number: Float) -> [UInt8] {
        (0..<4).map { UInt8(truncatingIfNeeded: number.bitPattern >> ($0 * 8)) }
    }

    func testDecodeKnownLittleEndianTemperature() {
        XCTAssertEqual(CPUTemperatureReader.decodeFloat([0, 128, 138, 66]), 69.25)
    }

    func testRejectsInvalidReadings() {
        XCTAssertNil(CPUTemperatureReader.decodeFloat([0, 1]))
        for invalid: Float in [.infinity, .nan, 0, 40, 121] {
            XCTAssertNil(CPUTemperatureReader.decodeFloat(bytes(invalid)))
        }
    }

    func testGroupSummary() {
        let group = CPUTemperatureReading.Group([62.8, 64, 60])
        XCTAssertEqual(group?.maximum, 64)
        XCTAssertEqual(group?.count, 3)
        XCTAssertNil(CPUTemperatureReading.Group([]))
    }

    func testManySensorsIgnoreHotspotProbes() {
        // 18 core sensors around 55–63 °C plus two hotspot probes at 76 °C.
        let values = (0..<18).map { 55 + Double($0 % 9) } + [76, 76]
        let group = CPUTemperatureReading.Group(values)
        XCTAssertEqual(group?.count, 20)
        XCTAssertLessThan(group?.maximum ?? 99, 70)
        XCTAssertGreaterThanOrEqual(group?.maximum ?? 0, 62)
    }

    func testSensorNamesMapToPartsOnEveryChip() {
        // M1/M2 performance + efficiency (all Tp), M3/M4 efficiency (Te), GPU, SSD, battery, palm rest, air, Intel.
        let expected: [String: CPUTemperatureReader.Part] = [
            "Tp09": .performance, "Tp1h": .performance, "Tp05": .performance, "Te05": .efficiency, "Te0S": .efficiency,
            "Tg0f": .gpu, "Tg05": .gpu, "TH0x": .ssd, "TB0T": .battery, "TB2T": .battery, "Ts0P": .palmRest,
            "TaLP": .airflow, "TC0P": .performance, "TG0D": .gpu]
        for (key, part) in expected { XCTAssertEqual(CPUTemperatureReader.part(of: key), part, key) }
        for key in ["TB0V", "Ts0S", "F0Ac", "Tp0", "PSTR", "TW0P"] { XCTAssertNil(CPUTemperatureReader.part(of: key), key) }
    }

    func testIntelFixedPointDecoding() {
        XCTAssertEqual(CPUTemperatureReader.decodeFixed([0x3C, 0x80]), 60.5)
        XCTAssertNil(CPUTemperatureReader.decodeFixed([0x00, 0x00]))
        XCTAssertNil(CPUTemperatureReader.decodeFixed([0x3C]))
    }

    func testThisMacFindsCPUSensorsWhenSMCIsReadable() throws {
        guard !CPUTemperatureReader.sensors.isEmpty else { throw XCTSkip("SMC indisponível neste ambiente") }
        XCTAssertTrue(CPUTemperatureReader.supports(""))
        XCTAssertNotNil(CPUTemperatureReader.read(modelIdentifier: "", sampledAt: 0))
    }
}
