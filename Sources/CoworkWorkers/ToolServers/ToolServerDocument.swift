import CoworkConfig
import Foundation

/// The file a row that reads its servers from disk is handed, in the shape it
/// reads: `mcpServers` JSON (claude, cursor) or `[mcp_servers.<name>]` TOML
/// (grok). Also the TOML spellings a flag-taking row like codex needs inside a
/// `-c key=value` argument.
public enum ToolServerDocument {
  public static func render(
    _ servers: [ResolvedToolServer],
    as format: ToolServerFileFormat,
  ) -> String {
    switch format {
    case .mcpServersJSON: json(servers)
    case .mcpServersTOML: toml(servers)
    }
  }

  private static func json(_ servers: [ResolvedToolServer]) -> String {
    var entries: [String: Any] = [:]
    for server in servers {
      var entry: [String: Any] = ["command": server.command, "args": server.args]
      if !server.environment.isEmpty {
        entry["env"] = server.environment
      }
      entries[server.name] = entry
    }
    let data = (try? JSONSerialization.data(
      withJSONObject: ["mcpServers": entries], options: [.prettyPrinted, .sortedKeys],
    )) ?? Data()
    return String(decoding: data, as: UTF8.self) + "\n"
  }

  private static func toml(_ servers: [ResolvedToolServer]) -> String {
    var lines: [String] = []
    for server in servers {
      lines.append("[mcp_servers.\(tomlKey(server.name))]")
      lines.append("command = \(tomlString(server.command))")
      lines.append("args = \(tomlArray(server.args))")
      lines.append("enabled = true")
      if !server.environment.isEmpty {
        lines.append("")
        lines.append("[mcp_servers.\(tomlKey(server.name)).env]")
        for (name, value) in server.environment.sorted(by: { $0.key < $1.key }) {
          lines.append("\(tomlKey(name)) = \(tomlString(value))")
        }
      }
      lines.append("")
    }
    return lines.joined(separator: "\n")
  }

  /// Safe bare keys stay readable; every other key is a quoted string so
  /// dots, quotes, brackets and line breaks retain their identity as data.
  private static func tomlKey(_ name: String) -> String {
    name.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil ? name : tomlString(name)
  }

  /// A TOML basic string: quoted, with every character that needs it escaped.
  public static func tomlString(_ text: String) -> String {
    var escaped = ""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": escaped += "\\\""
      case "\\": escaped += "\\\\"
      case "\n": escaped += "\\n"
      case "\r": escaped += "\\r"
      case "\t": escaped += "\\t"
      case ..." ", "\u{7F}": escaped += String(format: "\\u%04X", scalar.value)
      default: escaped.unicodeScalars.append(scalar)
      }
    }
    return "\"\(escaped)\""
  }

  public static func tomlArray(_ items: [String]) -> String {
    "[" + items.map(tomlString).joined(separator: ", ") + "]"
  }
}
