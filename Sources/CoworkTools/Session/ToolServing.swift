import CoworkWire

/// Run one MCP session over one input/output pair. Each factory call owns independent state.
public protocol ToolServing: Sendable {
  func run() async
}

public func toolServer(
  input: any ByteChannel,
  output: any ByteChannel,
  daemon: any DaemonCalling,
  hello: SessionHello,
  handlers: [any ToolHandling]? = nil,
) -> any ToolServing {
  MCPServer(input: input, output: output, daemon: daemon, hello: hello, handlers: handlers)
}
