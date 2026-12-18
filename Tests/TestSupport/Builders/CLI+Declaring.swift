import CoworkConfig

public extension CLI {
  /// This row, declaring that its program's MCP client opens with `revision`.
  func declaring(_ revision: String?) -> CLI {
    var row = self
    row.mcpProtocol = revision
    return row
  }
}
