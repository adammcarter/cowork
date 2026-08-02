import Foundation
import Testing

/// Drives the built `cowork` binary as a real MCP client would: JSON-RPC over stdio.
@Suite("cowork answers as an MCP server")
struct HelloToolTests {
    @Test("it lists the hello tool")
    func listsHello() throws {
        let replies = try ask([
            .initialize,
            .request(id: 2, method: "tools/list"),
        ])
        let tools = try #require(replies[2]?["tools"] as? [[String: Any]])
        #expect(tools.map { $0["name"] as? String } == ["hello"])
    }

    @Test("calling hello answers hello")
    func callingHello() throws {
        let replies = try ask([
            .initialize,
            .notification(method: "notifications/initialized"),
            .request(id: 3, method: "tools/call",
                     params: ["name": "hello", "arguments": [:]]),
        ])
        let content = try #require(replies[3]?["content"] as? [[String: Any]])
        #expect(content.first?["text"] as? String == "hello")
    }

    @Test("an unknown tool is refused, not answered")
    func unknownToolIsRefused() throws {
        let replies = try ask([
            .initialize,
            .notification(method: "notifications/initialized"),
            .request(id: 4, method: "tools/call",
                     params: ["name": "goodbye", "arguments": [:]]),
        ])
        let reply = try #require(replies[4])
        #expect(reply["isError"] as? Bool == true)
    }
}
