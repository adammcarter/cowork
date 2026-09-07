import CoworkConfig

/// Turns the servers a dispatch names into what the worker gets.
public protocol ToolServerResolving: Sendable {
  /// - Parameters:
  ///   - requests: the servers named, in order.
  ///   - row: the CLI row the worker runs as.
  ///   - declared: every `[mcp.<name>]`.
  ///   - values: the dispatch's tokens, filled into args and env values.
  ///   - workspaceProvisioned: whether the worker has a workspace cowork made,
  ///     the only place a servers file may be written.
  func resolve(
    _ requests: [ToolServerRequest],
    for row: any CLIDescribing,
    declared: [String: any ToolServerDescribing],
    values: TokenValues,
    workspaceProvisioned: Bool,
  ) throws(ToolServerRefusal) -> ToolServerHandover
}
