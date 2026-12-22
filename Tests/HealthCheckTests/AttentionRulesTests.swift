import XCTest
@testable import HealthCheck

final class AttentionRulesTests: XCTestCase {
    func testDiskClassifiesOnlyValidCapacity() {
        XCTAssertEqual(AttentionRules.diskLevel(capacity: 0, free: 0), .normal)
        XCTAssertEqual(AttentionRules.diskLevel(capacity: 500_000_000_000, free: 3_000_000_000), .critical)
        XCTAssertEqual(AttentionRules.diskLevel(capacity: 500_000_000_000, free: 23_000_000_000), .low)
        XCTAssertEqual(AttentionRules.diskLevel(capacity: 500_000_000_000, free: 32_000_000_000), .normal)
    }

    func testWarnsForSustainedPressureAndClearsAfterRecovery() {
        var rules = AttentionRules()
        rules.recordMemory(pressure: .warning, at: 30)
        rules.recordMemory(pressure: .warning, at: 35)
        XCTAssertFalse(rules.sustainedMemoryPressure)
        rules.recordMemory(pressure: .warning, at: 42)
        XCTAssertTrue(rules.sustainedMemoryPressure)
        rules.recordMemory(pressure: .normal, at: 44)
        rules.recordMemory(pressure: .normal, at: 51)
        XCTAssertTrue(rules.sustainedMemoryPressure)
        rules.recordMemory(pressure: .normal, at: 52)
        XCTAssertFalse(rules.sustainedMemoryPressure)
    }

    func testSleepGapIsNotEvidenceOfSustainedPressure() {
        var rules = AttentionRules()
        rules.recordMemory(pressure: .warning, at: 25)
        rules.recordMemory(pressure: .warning, at: 120)
        XCTAssertFalse(rules.sustainedMemoryPressure)
        rules.recordMemory(pressure: .critical, at: 121)
        XCTAssertTrue(rules.sustainedMemoryPressure)
    }
}
