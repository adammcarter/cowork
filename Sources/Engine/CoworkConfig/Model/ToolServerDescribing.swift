/// One `[mcp.<name>]` row: a tool server a dispatch may name.
public protocol ToolServerDescribing: Sendable {
  var command: String { get }
  var args: [String] { get }
  var environment: [String: String] { get }
}
