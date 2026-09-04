import Foundation

/// One `[mcp.<name>]` row: an MCP tool server the OWNER declared, in his own
/// global file, whole.
///
/// ```
///   [mcp.oracle]
///   command = "/opt/homebrew/bin/oracle"
///   args    = []
///     [mcp.oracle.env]
///     ORACLE_TRUST_MODE = "unsigned-dev"
/// ```
///
/// **A dispatch NAMES one of these and never defines one**, which is the whole
/// point of the type existing at all. A `tool_servers: ["oracle"]` argument
/// carries a name the owner already wrote down; it cannot carry a command, an
/// argument array or an environment. If it could, any agent that can dispatch —
/// including one that has read a poisoned file — could make cowork run anything
/// as the user.
///
/// That is the answer this codebase has already given twice. ADR 006 clause 1:
/// configuration stores credential REFERENCES and refuses literal values. ADR
/// 007 clause 5: a row SELECTS a reviewed verdict rule and can never author one,
/// because "configuration that can define success can lie". Same answer, third
/// place.
///
/// The universal shape of a server is a command, its arguments and its
/// environment; how a particular harness wants to be TOLD about one is the CLI
/// row's business (`mcp_args`, `mcp_server_args`, `mcp_env_args`), not this
/// type's. Cowork knows formats and never products.
public struct ToolServer: Equatable, Sendable {
    /// The explicit program to run, frozen to an absolute pathname when the
    /// snapshot loaded — the same treatment a `[cli.*]` executable gets, for the
    /// same reason: a name resolved a second time at spawn is a different
    /// question from the one the operator answered.
    public let command: String
    /// Which file was at `command` when the snapshot admitted this server.
    /// `nil` when nothing was there to look at.
    public let commandIdentity: FileIdentity?
    /// The arguments the server is launched with, exactly as declared. Empty is
    /// ordinary: a great many servers are a bare command.
    public let arguments: [String]
    /// The environment the SERVER process gets — not the worker's. Every entry
    /// goes through the locks a `[cli.*.env]` entry goes through: ADR 006 clause
    /// 6 keeps it from deciding what runs, and clause 1 keeps a literal secret
    /// out of a file the user may commit.
    public let environment: [String: String]

    public init(command: String,
                commandIdentity: FileIdentity? = nil,
                arguments: [String] = [],
                environment: [String: String] = [:]) {
        self.command = command
        self.commandIdentity = commandIdentity
        self.arguments = arguments
        self.environment = environment
    }

    /// What a `[mcp.<name>]` table may hold, closed for the reason every other
    /// table here is closed: a misspelled `commnd` that loaded and did nothing
    /// would be a user who believes they declared a server and finds out on the
    /// first dispatch that they did not.
    ///
    /// There is no `url`, and that absence is a statement rather than a gap:
    /// this build carries stdio servers, whose universal shape is a command, its
    /// arguments and its environment. A remote server is a different shape with
    /// a different set of things that can go wrong with it, and it arrives when
    /// it has been reviewed — refused by name until then, so nobody writes one
    /// and believes it took.
    static let keys: Set<String> = ["command", "args", "env"]

    /// The one server cowork provides itself: this binary in its `worker`
    /// mode, through which a worker speaks to its parent — `tell_parent`,
    /// `ask_parent`, `finish`.
    ///
    /// **Handed to every worker on every row that can carry a server, and
    /// never opted into.** A worker's voice is cowork's to provide, not a line
    /// in somebody's file: a machine whose owner forgot the line would have
    /// workers that cannot say they are stuck. The name is reserved — a
    /// `[mcp.worker]` in the file is refused — so what a worker is told to
    /// trust under this name is always this.
    public static let builtInWorkerName = "worker"

    public static func builtInWorker(at executable: String) -> ToolServer {
        ToolServer(command: executable, arguments: ["worker"])
    }

    /// Whether this name can be ONE server everywhere it has to appear.
    ///
    /// A name is rendered three ways before it reaches a worker, and all three
    /// are in play at once:
    ///
    /// ```
    ///   a key in a JSON object           {"mcpServers":{"oracle":{…}}}
    ///   a segment of a dotted TOML path  -c mcp_servers.oracle.command="…"
    ///   part of an allowlist entry       --allowed-tools mcp__oracle
    /// ```
    ///
    /// A dot would silently become a deeper path; a quote or a space would end
    /// the segment early; a slash or a control character would be escaped by one
    /// renderer and not another. So the accepted alphabet is narrow on purpose,
    /// and a name outside it is refused where it was written rather than mangled
    /// into something a harness reads differently from cowork.
    static func canBeOneServer(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        return name.utf8.allSatisfy { byte in
            (byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z"))
                || (byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z"))
                || (byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"))
                || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-")
        }
    }
}
