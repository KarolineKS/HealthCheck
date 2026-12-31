import XCTest
@testable import HealthCheck

final class PlotLayoutTests: XCTestCase {
    func testScaleNeverExceedsPercentageDomain() {
        XCTAssertEqual(PlotLayout.scaledValue(100.5, upperBound: 100), 100)
        XCTAssertEqual(PlotLayout.scaledValue(-0.5, upperBound: 100), 0)
        XCTAssertEqual(PlotLayout.scaledValue(.nan, upperBound: 100), 0)
        XCTAssertEqual(PlotLayout.upperBound(100, samples: [125]), 100)
    }

    func testDiskSparklineBaselineAndBoundsUseSameDomain() {
        let domain = PlotLayout.sparklineDomain([14.4, 15.0, 15.2, .nan, .infinity], tracksLevel: true)
        XCTAssertGreaterThan(domain.lowerBound, 0)
        XCTAssertTrue(domain.contains(14.4))
        XCTAssertTrue(domain.contains(15.2))
        XCTAssertEqual(PlotLayout.sparklineDomain([0, -1, .nan], tracksLevel: true), 0...1)
        XCTAssertEqual(PlotLayout.sparklineDomain([130, -20], tracksLevel: false), 0...100)
        XCTAssertTrue(PlotLayout.sparklineDomain([.greatestFiniteMagnitude], tracksLevel: true).upperBound.isFinite)
    }

    func testNetworkScaleLeavesSpaceForPeaks() {
        XCTAssertEqual(PlotLayout.upperBound(nil, samples: [0, .infinity, .nan]), 1)
        XCTAssertGreaterThan(PlotLayout.upperBound(nil, samples: [2_345_678]), 2_345_678)
    }

    func testMeterFitsEvenWhenNarrowerThanMinimumFill() {
        XCTAssertEqual(PlotLayout.meterWidth(0.1, available: 2, minimum: 4), 2)
        XCTAssertEqual(PlotLayout.meterWidth(1.7, available: 120), 120)
        XCTAssertEqual(PlotLayout.meterWidth(0, available: 120, minimum: 4), 0)
        XCTAssertEqual(PlotLayout.meterWidth(.nan, available: 120), 0)
    }

    func testTemperatureDomainFitsMeasuredExtremesAndThreshold() {
        let domain = PlotLayout.temperatureDomain([18, 115, .nan, .infinity, 900])
        XCTAssertEqual(domain, 10...120)
        XCTAssertTrue(domain.contains(95))
        XCTAssertEqual(PlotLayout.temperatureDomain([40, 74]), 30...110)
    }

    func testSegmentsAndGapsFitThinAndWideWidths() {
        for available in [8.0, 352.0, 1440.0] {
            let widths = PlotLayout.segmentWidths([900, 1, 27, 45], available: available, gap: 2)
            XCTAssertEqual(widths.reduce(0, +) + 6, available, accuracy: 1e-8)
            XCTAssertEqual(widths.count, 4)
            XCTAssertTrue(widths.allSatisfy { $0 > 0 })
        }
    }
}
