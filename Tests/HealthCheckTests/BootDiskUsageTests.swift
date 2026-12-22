import XCTest
@testable import HealthCheck

final class BootDiskUsageTests: XCTestCase {
    func testStartupContainerIsAccountedOnceAndRemainderIsNotCalledSystem() throws {
        let usage = try XCTUnwrap(decode(volumes: [
            volume("disk3s1", 13, ["System"]), volume("disk3s2", 2, ["Preboot"]),
            volume("disk3s3", 3, ["Recovery"]), volume("disk3s4", 1, ["VM"]),
            volume("disk3s5", 64, ["Data"]), volume("disk3s6", 3, [])
        ], free: 10))
        XCTAssertEqual(usage.capacity, 100)
        XCTAssertEqual(usage.amounts, [.system: 13, .support: 6, .data: 64, .other: 3, .unattributed: 4, .free: 10])
    }

    func testRejectsOverlappingAccountingInsteadOfInventingSpace() throws {
        XCTAssertNil(try decode(volumes: [volume("disk3s1", 20, ["System"]), volume("disk3s5", 75, ["Data"])], free: 10))
        XCTAssertNil(try decode(volumes: [volume("disk3s1", 20, ["System"]), volume("disk3s1", 20, ["Data"])], free: 10))
        XCTAssertNil(try decode(volumes: [volume("disk3s1", 20, ["System"])], free: 10))
    }

    private func volume(_ id: String, _ size: Int64, _ roles: [String]) -> [String: Any] {
        ["DeviceIdentifier": id, "CapacityInUse": size, "Roles": roles]
    }

    private func decode(volumes: [[String: Any]], free: Int64) throws -> BootDiskUsage? {
        let values: [[String: Any]] = [
            ["ContainerReference": "disk2", "CapacityCeiling": 80, "CapacityFree": 12, "Volumes": []],
            ["ContainerReference": "disk3", "CapacityCeiling": 100, "CapacityFree": free, "Volumes": volumes]
        ]
        let root = try PropertyListSerialization.data(fromPropertyList: ["APFSContainerReference": "disk3"], format: .binary, options: 0)
        let apfs = try PropertyListSerialization.data(fromPropertyList: ["Containers": values], format: .binary, options: 0)
        return BootDiskUsage.decode(rootInfo: root, apfsList: apfs)
    }
}
