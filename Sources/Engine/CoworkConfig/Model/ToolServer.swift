/// An `[mcp.<name>]` row, as loaded.
public struct ToolServer: ToolServerDescribing {
  public let command: String
  public let args: [String]
  public let environment: [String: String]
  public init(command: String, args: [String] = [], environment: [String: String] = [:]) {
    self.command = command
    self.args = args
    self.environment = environment
  }
}
