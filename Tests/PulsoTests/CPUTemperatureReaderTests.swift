import XCTest
@testable import Pulso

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

    func testMachineGateAndGroupSummary() {
        XCTAssertTrue(CPUTemperatureReader.supports("Mac15,6"))
        XCTAssertFalse(CPUTemperatureReader.supports("Mac15,7"))
        XCTAssertNil(CPUTemperatureReader.read(modelIdentifier: "Mac15,7", sampledAt: 0))
        let group = CPUTemperatureReading.Group([62.8, 64, 60])
        XCTAssertEqual(group?.maximum, 64)
        XCTAssertEqual(group?.count, 3)
        XCTAssertNil(CPUTemperatureReading.Group([]))
    }
}
