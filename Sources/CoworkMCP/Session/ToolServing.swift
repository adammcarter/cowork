/// Run one MCP session over one input/output pair. Each factory call owns independent state.
public protocol ToolServing: Sendable {
  func run() async
}
