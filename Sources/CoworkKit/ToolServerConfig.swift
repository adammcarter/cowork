import Foundation

/// The MCP config file cowork writes for ONE dispatch, and takes away again.
///
/// A harness that takes its servers as a FILE is pointed at this one through the
/// row's `mcp_args`. What is in it is the whole definition of every server the
/// dispatch named — command, arguments and environment — in the `mcpServers`
/// object shape, which is the format claude reads and the one the owner's own
/// hand-written file already used.
///
/// **A format, never a product.** Cowork does not know what claude is; it knows
/// one documented shape for describing stdio MCP servers and writes it. A
/// harness that wants a different shape does not get this file — it gets
/// `mcp_server_args`, which is how codex is served, and the reason there are two
/// routes at all.
///
/// **Why a file and not argv.** A server's environment is the natural home for a
/// token, and argv is readable by every process running as this user. The file
/// is 0600 inside an enclosure sealed 0500 under cowork's own records, so the
/// environment reaches the harness without being published to the machine. The
/// repeated-flag route cannot offer that, which is exactly why `[mcp.*.env]`
/// goes through `CredentialShapedName.isACredentialEnvironmentName` at load: on
/// that route a value WILL be in argv, so a value that must not be is refused
/// where it was written rather than leaked where it was used.
///
/// **It is not swept, and that is a decision rather than a gap.** The standing
/// carrier carries a durable claim because a row's `standing_file` may name a
/// path outside cowork's records that a LATER dispatch would read as its own.
/// This file has no such hazard: its location is cowork's own per-dispatch
/// directory, minted from an identifier nobody supplies, so an orphan left by a
/// SIGKILLed station is unreachable by any other dispatch and goes when the
/// dispatch's records go.
/// The shapes a servers file may take. Two renderings of the same universal
/// server — a command, its arguments, its environment — for the two harnesses
/// that read a file from their own directory rather than take a flag.
public enum ToolServerFileFormat: String, Equatable, Sendable, CaseIterable {
    /// `{"mcpServers": {...}}` — what cursor reads from `.cursor/mcp.json`, and
    /// the same document claude is pointed at through `--mcp-config`.
    case mcpServersJSON = "mcp_servers_json"
    /// `[mcp_servers.<name>]` tables — what grok reads from `.grok/config.toml`.
    case mcpServersTOML = "mcp_servers_toml"
}

enum ToolServerConfig {

    /// The enclosure and the one name cowork ever gives this file. A name is
    /// enough to keep two dispatches apart because the DIRECTORY already is:
    /// identifiers are minted, never supplied.
    static let enclosureName = "mcp"
    static let filename = "servers.json"

    /// One stdio server, as the `mcpServers` shape spells it.
    ///
    /// `type` is written out rather than left implicit: the shape has grown
    /// remote transports, and a reader that defaults an absent type is a reader
    /// that could default it differently next release.
    private struct Entry: Encodable {
        let type = "stdio"
        let command: String
        let args: [String]
        let env: [String: String]
    }

    private struct Document: Encodable {
        let mcpServers: [String: Entry]
    }

    /// The file's bytes for these servers, in the caller's own naming.
    ///
    /// Sorted keys, so one set of servers produces one file twice running — a
    /// dictionary's order is not a fact about the configuration, and a file that
    /// moved between launches would make two identical dispatches two different
    /// snapshots.
    ///
    /// Slashes unescaped for the reason `Invocation.mcpRendered` gives: the same
    /// bytes have to be readable as TOML on the other route, and one rendering
    /// that is right in both places beats two that can drift.
    static func document(for servers: [(name: String, server: ToolServer)]) -> [UInt8] {
        let entries = Dictionary(
            servers.map { ($0.name, Entry(command: $0.server.command,
                                          args: $0.server.arguments,
                                          env: $0.server.environment)) },
            uniquingKeysWith: { _, last in last })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Strings in, strings out: a throw here would mean Foundation itself is
        // broken rather than a value being unencodable.
        return Array(try! encoder.encode(Document(mcpServers: entries)))
    }

    /// The same servers in the shape a harness wants.
    static func document(for servers: [(name: String, server: ToolServer)],
                         as format: ToolServerFileFormat) -> [UInt8] {
        switch format {
        case .mcpServersJSON: return document(for: servers)
        case .mcpServersTOML: return toml(for: servers)
        }
    }

    /// `[mcp_servers.<name>]` tables, one per server, names and keys sorted so
    /// one set of servers is one file twice running. Values are TOML basic
    /// strings with the four escapes that matter — backslash, quote, newline,
    /// control characters — so a value can never open a second key.
    private static func toml(for servers: [(name: String, server: ToolServer)]) -> [UInt8] {
        var out = ""
        for (name, server) in servers.sorted(by: { $0.name < $1.name }) {
            out += "[mcp_servers.\(name)]\n"
            out += "command = \(tomlString(server.command))\n"
            out += "args = [" + server.arguments.map(tomlString).joined(separator: ", ") + "]\n"
            out += "enabled = true\n"
            if !server.environment.isEmpty {
                out += "\n[mcp_servers.\(name).env]\n"
                for key in server.environment.keys.sorted() {
                    out += "\(key) = \(tomlString(server.environment[key] ?? ""))\n"
                }
            }
            out += "\n"
        }
        return Array(out.utf8)
    }

    private static func tomlString(_ value: String) -> String {
        var escaped = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            case "\n": escaped += "\\n"
            case "\r": escaped += "\\r"
            case "\t": escaped += "\\t"
            case let c where c.value < 0x20 || c.value == 0x7F:
                escaped += String(format: "\\u%04X", c.value)
            default: escaped.unicodeScalars.append(scalar)
            }
        }
        return "\"" + escaped + "\""
    }

    /// Claim the file a FILE-READING harness looks for, inside the worker's own
    /// directory, and write it — or say why not. `path` is `<dir>/<file>`,
    /// validated at load; the directory is the enclosure `CarriedFile` seals.
    static func claiming(_ servers: [(name: String, server: ToolServer)],
                         as format: ToolServerFileFormat, at path: String,
                         in workspace: URL) -> CarriedFile.Claiming {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else {
            return .refused("\(path) is not <directory>/<file>, which is the only shape a servers file may have")
        }
        return CarriedFile.claiming(document(for: servers, as: format), named: parts[1],
                                    inside: parts[0], under: workspace)
    }

    /// Claim this dispatch's config file and write it, or say why not.
    static func claiming(_ servers: [(name: String, server: ToolServer)],
                         under dispatchDirectory: URL) -> CarriedFile.Claiming {
        CarriedFile.claiming(document(for: servers), named: filename,
                             inside: enclosureName, under: dispatchDirectory)
    }
}
