import Foundation
import XCTest
@testable import HealthCheck

final class ThermalPressureTests: XCTestCase {
    func testPressureLabelsDescribeSeverityNotTemperature() {
        let states: [ProcessInfo.ThermalState] = [.nominal, .fair, .serious, .critical]
        XCTAssertEqual(states.map(\.label), ["Normal", "Moderada", "Alta", "Crítica"])
        XCTAssertFalse(states.contains { $0.label.contains("°") })
    }

    func testNominalDoesNotImplyColdCPU() {
        XCTAssertTrue(ProcessInfo.ThermalState.nominal.thermalExplanation.contains("não quer dizer que a CPU esteja fria"))
    }
}
