import CoworkConfig
import CoworkContract

/// Turns the servers a dispatch names into what the worker gets.
public protocol ToolServerResolving: Sendable {
  /// - Parameters:
  ///   - requests: the servers named, in order.
  ///   - row: the CLI row the worker runs as.
  ///   - declared: every `[mcp.<name>]`.
  ///   - values: the dispatch's tokens, filled into args and env values.
  ///   - carrier: what hands the servers over: the row, in a workspace cowork
  ///     made or not, or the session's handshake.
  func resolve(
    _ requests: [ToolServerRequest],
    for row: any CLIDescribing,
    declared: [String: any ToolServerDescribing],
    values: TokenValues,
    carrier: ToolServerCarrier,
  ) throws(ToolServerRefusal) -> ToolServerHandover
}

public extension ToolServerResolving {
  /// The servers as the row itself hands them over.
  ///
  /// - Parameter workspaceProvisioned: whether the worker has a workspace
  ///   cowork made, the only place a servers file may be written.
  func resolve(
    _ requests: [ToolServerRequest],
    for row: any CLIDescribing,
    declared: [String: any ToolServerDescribing],
    values: TokenValues,
    workspaceProvisioned: Bool,
  ) throws(ToolServerRefusal) -> ToolServerHandover {
    try resolve(
      requests,
      for: row,
      declared: declared,
      values: values,
      carrier: .row(workspaceProvisioned: workspaceProvisioned),
    )
  }
}
