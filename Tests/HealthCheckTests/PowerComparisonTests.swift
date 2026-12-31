import XCTest
@testable import HealthCheck

final class PowerComparisonTests: XCTestCase {
    func testRecentMedianIgnoresOutlierAndDoesNotOverlapReference() throws {
        let start = Date(timeIntervalSince1970: 1000)
        let values: [Double] = [18, 17, 19, 90, 10, 11, 10, 9, 10]
        let samples = values.enumerated().map { Sample(date: start.addingTimeInterval(Double($0.offset) * 10), value: $0.element) }
        let before = try XCTUnwrap(PowerComparison.recent(Array(samples.prefix(4))))
        XCTAssertEqual(before.watts, 18.5)
        XCTAssertNil(PowerComparison.recent(Array(samples.prefix(7)), after: before.end))
        let after = try XCTUnwrap(PowerComparison.recent(samples, after: before.end))
        XCTAssertEqual(after.watts, 10)
        XCTAssertEqual(PowerComparison.change(before: before, after: after), .lower(8.5))
    }

    func testRejectsGapsAndDoesNotClaimSmallChanges() {
        let start = Date(timeIntervalSince1970: 1000)
        let samples = [0, 1, 2, 30].map { Sample(date: start.addingTimeInterval(Double($0)), value: 12) }
        XCTAssertNil(PowerComparison.recent(samples))
        XCTAssertEqual(PowerComparison.change(before: .init(end: start, watts: 20),
                                              after: .init(end: start, watts: 21)), .similar)
    }
}
