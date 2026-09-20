/// The format of the servers file cowork writes for a row that reads one.
public enum ToolServerFileFormat: String, Equatable, Sendable, CaseIterable {
  case mcpServersJSON = "mcp_servers_json"
  case mcpServersTOML = "mcp_servers_toml"
}
