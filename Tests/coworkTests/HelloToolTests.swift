import Foundation
import Testing

/// Drives the built `cowork` binary as a real MCP client would: JSON-RPC over stdio.
@Suite struct `cowork answers as an MCP server` {
    @Test func `it lists the hello tool`() throws {
        let replies = try ask([
            .initialize,
            .request(id: 2, method: "tools/list"),
        ])
        let tools = try #require(replies[2]?["tools"] as? [[String: Any]])
        #expect(tools.map { $0["name"] as? String } == ["hello"])
    }

    @Test func `calling hello answers hello`() throws {
        let replies = try ask([
            .initialize,
            .notification(method: "notifications/initialized"),
            .request(id: 3, method: "tools/call",
                     params: ["name": "hello", "arguments": [:]]),
        ])
        let content = try #require(replies[3]?["content"] as? [[String: Any]])
        #expect(content.first?["text"] as? String == "hello")
    }

    @Test func `an unknown tool is refused, not answered`() throws {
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
