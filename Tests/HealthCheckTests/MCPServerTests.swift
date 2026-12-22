import XCTest
@testable import HealthCheck

@MainActor
final class MCPServerTests: XCTestCase {
    private func send(_ json: String, _ state: MCPServer.State) async -> [String: Any]? {
        guard let reply = await MCPServer.handle(Data(json.utf8), state: state) else { return nil }
        return try? JSONSerialization.jsonObject(with: reply) as? [String: Any]
    }

    func testInitializeEchoesProtocolVersionAndAnnouncesTools() async {
        let reply = await send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#, .init())
        let result = reply?["result"] as? [String: Any]
        XCTAssertEqual(result?["protocolVersion"] as? String, "2025-03-26")
        XCTAssertNotNil((result?["capabilities"] as? [String: Any])?["tools"])
        XCTAssertEqual((result?["serverInfo"] as? [String: Any])?["name"] as? String, "healthcheck")
    }

    func testNotificationsGetNoReply() async {
        let reply = await send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, .init())
        XCTAssertNil(reply)
    }

    func testEveryToolIsReadOnlyWithAValidSchema() async {
        let reply = await send(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#, .init())
        let tools = (reply?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        XCTAssertEqual(tools.count, MCPServer.tools.count)
        for tool in tools {
            let annotations = tool["annotations"] as? [String: Any]
            XCTAssertEqual(annotations?["readOnlyHint"] as? Bool, true)
            XCTAssertEqual(annotations?["destructiveHint"] as? Bool, false)
            XCTAssertEqual((tool["inputSchema"] as? [String: Any])?["type"] as? String, "object")
        }
    }

    func testGlossaryToolAndErrors() async {
        let state = MCPServer.State()
        let reply = await send(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"glossary","arguments":{"term":"swap"}}}"#, state)
        let content = ((reply?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first
        XCTAssertTrue((content?["text"] as? String ?? "").contains("Swap"))

        let unknown = await send(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"rm_rf"}}"#, state)
        XCTAssertEqual((unknown?["error"] as? [String: Any])?["code"] as? Int, -32602)
        let method = await send(#"{"jsonrpc":"2.0","id":5,"method":"resources/write"}"#, state)
        XCTAssertEqual((method?["error"] as? [String: Any])?["code"] as? Int, -32601)
        let broken = await send("não é json", state)
        XCTAssertEqual((broken?["error"] as? [String: Any])?["code"] as? Int, -32700)
    }
}
