import XCTest
@testable import HealthCheck

final class WindowInventoryTests: XCTestCase {
    func testCountsRegularOnscreenWindowsByOwnerWithoutDuplicates() {
        let rows = [
            candidate(1, pid: 10), candidate(2, pid: 10), candidate(1, pid: 10),
            candidate(3, pid: 11), candidate(4, pid: 12),
            candidate(5, pid: 11, layer: 12), candidate(6, pid: 11, onscreen: false),
            candidate(7, pid: 11, width: 5), candidate(8, pid: 11, alpha: 0)
        ]
        XCTAssertEqual(WindowInventory.count(rows, appPIDs: [10, 11]), [10: 2, 11: 1])
    }

    func testEmptyScopeDoesNotLeakOtherProcesses() {
        XCTAssertEqual(WindowInventory.count([candidate(1, pid: 10)], appPIDs: []), [:])
    }

    private func candidate(_ id: UInt32, pid: Int32, layer: Int = 0, onscreen: Bool = true,
                           width: CGFloat = 800, alpha: Double = 1) -> WindowInventory.Candidate {
        .init(pid: pid, windowID: id, layer: layer, onScreen: onscreen,
              frame: CGRect(x: 0, y: 0, width: width, height: 600), alpha: alpha)
    }
}
