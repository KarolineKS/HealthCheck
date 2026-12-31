import XCTest
@testable import HealthCheck

final class PortEvidenceTests: XCTestCase {
    func testAcceptsOnlyBoundEndpoints() {
        XCTAssertEqual(PortStore.boundEndpoint("[::1]:5432")?.0, "[::1]")
        XCTAssertEqual(PortStore.boundEndpoint("*:5353")?.1, 5353)
        XCTAssertNil(PortStore.boundEndpoint("*:*"))
        XCTAssertNil(PortStore.boundEndpoint("127.0.0.1:5000->127.0.0.1:6000"))
        XCTAssertNil(PortStore.boundEndpoint("*:65536"))
    }

    func testLsofParsesTCPAndUDPWithoutBorrowingPreviousProcessFields() {
        let data = "p10\ncPython\nLkarol\nf3\nPTCP\nn127.0.0.1:8123\np11\ncnode\nn*:5555\nf4\nPUDP\nn*:5353\n"
        let result = PortStore.parse(data)
        XCTAssertEqual(result.map(\.proto), ["TCP", "UDP"])
        XCTAssertEqual(result.map(\.pid), [10, 11])
    }

    func testBrowserAddressDoesNotAssumeExternalBindOrUDPIsWeb() {
        let tcp = PortEntry(port: 443, proto: "TCP", addresses: ["[::1]"], pid: 10, command: "node", user: "a")
        let udp = PortEntry(port: 443, proto: "UDP", addresses: ["*"], pid: 10, command: "node", user: "a")
        let nic = PortEntry(port: 8080, proto: "TCP", addresses: ["192.168.1.5"], pid: 10, command: "node", user: "a")
        XCTAssertEqual(tcp.url?.absoluteString, "https://[::1]:443")
        XCTAssertEqual(tcp.exposure.label, "Só este Mac")
        XCTAssertNil(udp.url)
        XCTAssertNil(nic.url)
        XCTAssertFalse(nic.isDockerListener)
    }
}
