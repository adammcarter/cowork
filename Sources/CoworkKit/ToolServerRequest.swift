import Foundation

/// What ONE entry of a dispatch's `tool_servers` asks for: a server the owner
/// declared, and — optionally — the environment values THIS piece of work needs
/// it started with.
///
/// ```
///   "oracle"                                  the declaration, exactly as written
///   {"name": "oracle",                        the same declaration, this project
///    "env": {"ORACLE_ROOT_DIR": "/repos/x",
///            "ORACLE_AGENT":    "lane-inline"}}
/// ```
///
/// **This is still a NAME, not a definition.** The owner's `[mcp.<name>]` table
/// remains the only place a command and its arguments are ever written; an
/// entry here selects one and may qualify what it is pointed at. `command` and
/// `args` are refused BY NAME at the tool surface rather than ignored, because a
/// dispatch that could set them would be an execution primitive handed to
/// anything able to dispatch, including an agent that has just read a poisoned
/// file (ADR 002; ADR 006 clause 1; ADR 007 clause 5).
///
/// **And the environment is not a loophole in that.** Every entry goes through
/// `ChildEnvironment.notAdmitting` — the same function a `[mcp.*.env]` line
/// meets at load — so a dispatch cannot hand a server `DYLD_INSERT_LIBRARIES`
/// (which would be defining what runs inside it) and cannot hand it a
/// credential-shaped value (which would put a secret in an argument that gets
/// logged). What is left is what the owner's own file could have said, chosen
/// per dispatch instead of per machine.
public struct ToolServerRequest: Equatable, Sendable, ExpressibleByStringLiteral {
    /// The name of a server the owner declared, or of cowork's built-in
    /// `worker`, which is refused as already present.
    public let name: String
    /// What this dispatch wants MERGED over the declaration's own environment:
    /// a key in both takes this value, a key only in the declaration survives,
    /// a key only here is added. Empty is the ordinary case, and it is exactly
    /// what a bare string means.
    public let environment: [String: String]

    public init(name: String, environment: [String: String] = [:]) {
        self.name = name
        self.environment = environment
    }

    /// A bare name, so `["oracle"]` reads the same in Swift as it does on the
    /// wire and the string form stays the cheap one to write.
    public init(stringLiteral name: String) {
        self.init(name: name)
    }

    /// The bounds, because this is worker-supplied text that is written into a
    /// durable record and read back by every later process — the same reason
    /// `DeclarationChannel` bounds a deliverable. Generous enough that no honest
    /// use meets them: a project root, an agent's name, a mode word.
    public static let maximumEnvironmentEntries = 32
    public static let maximumEnvironmentKeyBytes = 256
    public static let maximumEnvironmentValueBytes = 4096

    /// Why this request may not be honoured, or `nil` when it may. Shape only —
    /// whether the NAME is a server this configuration declares is the
    /// dispatcher's question, asked against a snapshot this type has never seen.
    enum NotHonoured: Equatable {
        case notOneServer
        case keyNotAdmitted(key: String, why: ChildEnvironment.NotAdmitted)
        case tooLarge(because: String)
    }

    func notHonoured() -> NotHonoured? {
        guard ToolServer.canBeOneServer(name) else { return .notOneServer }
        guard environment.count <= Self.maximumEnvironmentEntries else {
            return .tooLarge(because: "\(environment.count) environment entries, and "
                + "\(Self.maximumEnvironmentEntries) is the most one server takes")
        }
        // Sorted, so one request refuses on the same key twice running rather
        // than on whichever the dictionary happened to yield first.
        for key in environment.keys.sorted() {
            if let why = ChildEnvironment.notAdmitting(key) {
                return .keyNotAdmitted(key: key, why: why)
            }
            guard key.utf8.count <= Self.maximumEnvironmentKeyBytes else {
                return .tooLarge(because: "the key at \(key.utf8.count) bytes, and "
                    + "\(Self.maximumEnvironmentKeyBytes) is the most a key takes")
            }
            guard environment[key]!.utf8.count <= Self.maximumEnvironmentValueBytes else {
                return .tooLarge(because: "\(key) at \(environment[key]!.utf8.count) bytes, "
                    + "and \(Self.maximumEnvironmentValueBytes) is the most a value takes")
            }
        }
        return nil
    }

    /// The declaration, pointed where this dispatch asked. The command, its
    /// arguments and its frozen identity are the OWNER'S and are carried
    /// through untouched; only the environment is merged, and only this way
    /// round.
    func merged(over declared: ToolServer) -> ToolServer {
        guard !environment.isEmpty else { return declared }
        return ToolServer(command: declared.command,
                          commandIdentity: declared.commandIdentity,
                          arguments: declared.arguments,
                          environment: declared.environment.merging(environment) { _, mine in
                              mine
                          })
    }
}
