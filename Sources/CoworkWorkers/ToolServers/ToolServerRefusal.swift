/// Why the named servers cannot be handed to this row.
public enum ToolServerRefusal: Error, Equatable, Sendable {
  /// A name with no `[mcp.<name>]` declaration.
  case notDeclared(String)
  case namedTwice(String)
  /// The row has neither `mcp_args`, `mcp_server_args` nor `mcp_file`.
  case rowTakesNoServers
  /// A row that reads its servers from a file needs a provisioned workspace to
  /// write it into; cowork writes nothing into a caller's own directory.
  case fileNeedsAProvisionedWorkspace(file: String)
  /// An override of a variable that would change how the server itself runs.
  case protectedOverride(server: String, variable: String)
  /// Overrides are bare ASCII UPPER_SNAKE identifiers, never serialized syntax.
  case invalidOverride(server: String, variable: String)
  /// A row's `mcp_variable` that cowork cannot set: not a plain name, a
  /// protected one, or a base that is not a JSON object leaving the servers
  /// key to cowork.
  case unusableVariable(String)
}
