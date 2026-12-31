import XCTest
@testable import HealthCheck

final class ConnectionEvidenceTests: XCTestCase {
    func testConnectionIdentityAndScope() {
        let records = "p444\ncSafari\nf1\nPTCP\nn127.0.0.1:1234->127.0.0.1:9999\nf2\nPTCP\nn127.0.0.1:1234->127.0.0.1:9999\nf3\nPUDP\nn127.0.0.1:1234->127.0.0.1:9999\nf4\nPTCP\nn127.0.0.1:0->127.0.0.1:9999\np445\ncSafari\nf5\nPTCP\nn[::1]:2223->[::1]:9999\n"
        let result = PortStore.establishedConnections(records)
        XCTAssertEqual(result.map(\.pid), [444,445])
        XCTAssertEqual(result.map(\.remote), ["127.0.0.1:9999","[::1]:9999"])
        XCTAssertEqual(result.map(\.id), PortStore.establishedConnections(records).map(\.id))
    }
}
