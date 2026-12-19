/// Where a worker is handed its tool servers.
public enum ToolServerCarrier: Equatable, Sendable {
  /// The row's own `mcp_args`, `mcp_server_args` or servers file. A file is
  /// written only into a workspace cowork provisioned.
  case row(workspaceProvisioned: Bool)
  /// The session's handshake, which carries them whatever the row's arguments
  /// say: an ACP session's `session/new`, where every agent must accept a
  /// stdio server.
  case sessionHandshake
}
