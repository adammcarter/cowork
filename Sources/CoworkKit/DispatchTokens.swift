import Foundation

/// The words a dispatch knows about itself, filled into whatever the owner's
/// file says about a worker's surroundings.
///
/// **One standard, not a special case per table.** The config is where the
/// owner plugs concrete programs into an abstract cowork, and a value in it
/// that has to say WHICH dispatch is running — a ledger's author column, a
/// lane's label, a cache keyed by workspace — would otherwise be hand-typed by
/// every dispatching agent, each spelling it its own way or forgetting.
/// Written once as `"{model}"`, it is right for every dispatch. The same
/// tokens `args` has always taken, applied the same way to every other
/// owner-authored string that reaches a worker: a row's environment, a tool
/// server's environment and arguments, and an inline environment a dispatch
/// supplies.
///
/// ```
///   {model}      the model half of the backend id, or the row's own name when
///                the dispatch named none — a bare row runs at its default and
///                the row's name is the honest word for that
///   {effort}     the effort named at dispatch, or nothing
///   {workspace}  the worker's directory, or nothing
/// ```
///
/// `{task}` is deliberately NOT here. The task is delivered where the row says
/// and nowhere else; a token that copied it into every variable would carry a
/// brief into places nothing redacts. And keys are never filled, only values:
/// a key is a name the owner chose, and one that changed per dispatch would be
/// a variable nobody could look up.
public struct DispatchTokens: Equatable, Sendable {
    public let model: String
    public let effort: String?
    public let workspace: String?

    public init(model: String, effort: String? = nil, workspace: String? = nil) {
        self.model = model
        self.effort = effort
        self.workspace = workspace
    }

    /// Nothing known: every token is left exactly as written. What a
    /// configuration read, before any dispatch, sees.
    public static let none = DispatchTokens(model: "", effort: nil, workspace: nil)

    /// The words for one dispatch, from the backend id as dispatched and the
    /// row it resolved to.
    public static func of(backend: String, row: String, effort: String?,
                          workspace: String?) -> DispatchTokens {
        let model = backend.hasPrefix(row + "/") ? String(backend.dropFirst(row.count + 1)) : row
        return DispatchTokens(model: model, effort: effort, workspace: workspace)
    }

    public func fill(_ value: String) -> String {
        var filled = value
        if !model.isEmpty { filled = filled.replacingOccurrences(of: "{model}", with: model) }
        if let effort { filled = filled.replacingOccurrences(of: "{effort}", with: effort) }
        if let workspace { filled = filled.replacingOccurrences(of: "{workspace}", with: workspace) }
        return filled
    }

    /// Values filled, keys untouched.
    public func fill(_ environment: [String: String]) -> [String: String] {
        environment.mapValues(fill)
    }

    /// A server's environment and arguments filled. Its command is not: the
    /// command is the one thing a dispatch may never reach, and a token there
    /// would be a door for one.
    public func fill(_ server: ToolServer) -> ToolServer {
        ToolServer(command: server.command, commandIdentity: server.commandIdentity,
                   arguments: server.arguments.map(fill), environment: fill(server.environment))
    }
}
