import Foundation

/// The shape of the JSON document cowork puts in a row's `mcp_variable`: the
/// row's own base object, with the servers under the format's own key.
public enum ToolServerVariableFormat: String, Equatable, Sendable, CaseIterable {
  /// `{"mcpServers": {"<name>": {"command", "args", "env"}}}`.
  case mcpServersJSON = "mcp_servers_json"
  /// `{"mcp": {"servers": {"<name>": {"type": "local", "command": [command, args...],
  /// "environment"}}}}`.
  case mcpLocalServersJSON = "mcp_local_servers_json"

  /// The top-level key the servers go under. It is cowork's alone: a base that
  /// sets it is refused, so no server reaches the worker but the ones resolved.
  public var serversKey: String {
    switch self {
    case .mcpServersJSON: "mcpServers"
    case .mcpLocalServersJSON: "mcp"
    }
  }

  /// A row's `mcp_variable_base` as the one JSON object it must be, or nil
  /// when it is not JSON or not an object.
  public static func baseObject(_ text: String) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
  }
}
