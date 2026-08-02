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
    ListTools.Result(tools: [
        Tool(name: "hello",
             description: "Says hello.",
             inputSchema: .object(["type": .string("object"), "properties": .object([:])]))
    ])
}

await server.withMethodHandler(CallTool.self) { request in
    guard request.name == "hello" else {
        return CallTool.Result(content: [.text(text: "no such tool: \(request.name)", annotations: nil, _meta: nil)], isError: true)
    }
    return CallTool.Result(content: [.text(text: hello(), annotations: nil, _meta: nil)])
}

try await server.start(transport: StdioTransport())
await server.waitUntilCompleted()
