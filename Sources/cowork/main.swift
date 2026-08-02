import CoworkKit
import MCP

// The thin layer. Everything here is translation: MCP request in,
// CoworkKit call, MCP result out. Meaning lives in CoworkKit.

let server = Server(
    name: "cowork",
    version: "0.0.1",
    capabilities: .init(tools: .init())
)

await server.withMethodHandler(ListTools.self) { _ in
    ListTools.Result(tools: [])
}

try await server.start(transport: StdioTransport())
await server.waitUntilCompleted()
