import XCTest
@testable import HealthCheck

final class CleanupReceiptTests: XCTestCase {
    func testReceiptCountsOnlySuccessfulFullPathsEvenWithDuplicateFilenames() {
        let good = item("/fixture/cache-a/index", size: 120)
        let bad = item("/fixture/cache-b/index", size: 300)
        let unrelated = item("/fixture/downloads/other", size: 600)
        let cache = CleanupCategory(id: "cache", title: "Caches", subtitle: "", symbol: "", items: [good, bad])
        let other = CleanupCategory(id: "other", title: "Outros", subtitle: "", symbol: "", items: [unrelated])
        let summary = CleanupReceipt.summarize([cache, other], succeeded: [good.id])
        XCTAssertEqual(summary.map(\.id), ["cache"])
        XCTAssertEqual(summary.first?.count, 1)
        XCTAssertEqual(summary.first?.estimate, 120)
    }

    func testObservedDeltaDoesNotUseEstimateOrDiscardANegativeChange() {
        XCTAssertEqual(receipt(before: .init(total: 200, free: 20),
                               after: .init(total: 200, free: 17)).diskChange, -3)
        XCTAssertEqual(receipt(before: .init(total: 200, free: 20),
                               after: .init(total: 200, free: 20)).diskChange, 0)
        XCTAssertNil(receipt(before: .init(total: 200, free: 20),
                             after: .init(total: 201, free: 23)).diskChange)
        XCTAssertNil(receipt(before: .init(), after: .init()).diskChange)
    }

    private func item(_ path: String, size: Int64) -> CleanupItem {
        let url = URL(fileURLWithPath: path)
        return CleanupItem(url: url, name: url.lastPathComponent, detail: nil, size: size, safety: .review, lastUsed: nil)
    }

    private func receipt(before: DiskSnapshot, after: DiskSnapshot) -> CleanupReceipt {
        CleanupReceipt(action: .delete, categories: [.init(id: "cache", title: "Caches", count: 1, estimate: 100)],
                       failedNames: [], diskBefore: before, diskAfter: after, date: Date())
    }
}
