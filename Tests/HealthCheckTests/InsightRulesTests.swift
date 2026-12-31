import XCTest
@testable import HealthCheck

final class InsightRulesTests: XCTestCase {
    func testCPUInsightNeedsRecentContinuousEvidence() {
        let start = Date(timeIntervalSince1970: 1000)
        func series(_ values: [Double], step: Double = 5) -> [Sample] {
            values.enumerated().map { Sample(date: start.addingTimeInterval(Double($0.offset) * step), value: $0.element) }
        }
        let busy = series([90, 91, 88, 93])
        XCTAssertEqual(InsightRules.sustainedCPU(busy, now: start.addingTimeInterval(15)),
                       .init(seconds: 15, floor: 88))
        XCTAssertNil(InsightRules.sustainedCPU(busy, now: start.addingTimeInterval(40)))
        XCTAssertNil(InsightRules.sustainedCPU(series([10, 22, 15, 98]), now: start.addingTimeInterval(15)))
        XCTAssertNil(InsightRules.sustainedCPU(series([95, 94, 93, 99], step: 10), now: start.addingTimeInterval(30)))
    }
}
