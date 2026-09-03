import Foundation

/// The cooperative attribution cowork records for one dispatch (ADR 015).
///
/// Each accepting server derives this once under ADR 015. A root which is not
/// present in the host is freshly minted; absence never becomes a shared unknown
/// attribution bucket.
public struct Lineage: Equatable, Sendable {
    public let parent: String
    public let root: String

    /// Mint `s_` plus a fresh UUID, with `parent == root`.
    public static func minted() -> Lineage {
        let root = "s_" + UUID().uuidString
        return Lineage(parent: root, root: root)
    }

    /// A root spelt out of an agent's own session id, so the same agent session
    /// is the same lineage however many times it connects.
    ///
    /// The `s_` shape is kept, because a root is a root wherever it came from
    /// and nothing downstream should have to ask which of the three answers
    /// below produced this one.
    static func root(of session: AgentSessionIdentity) -> String {
        "s_" + session.nativeSessionID
    }

    /// Derive from non-empty `COWORK_DISPATCH_ID` and `COWORK_ROOT_ID`, then
    /// from the agent session that launched this cowork, and only then from a
    /// freshly minted root.
    ///
    /// **THE MIDDLE STEP IS WHY A RECONNECT NO LONGER LOSES A SESSION'S WORK.**
    /// Until it existed a top-level session had no `COWORK_ROOT_ID` — nothing
    /// hands one to the first cowork in a chain — so every connection minted a
    /// root of its own, and `dispatch_list scope: session` answered nothing
    /// after a `/mcp reconnect`. "Session" meant "this server process" only
    /// because a server WAS a session; under a daemon that is no longer true,
    /// and the honest meaning is the AGENT session the user is sitting in.
    /// Measured: four records made by one Claude session either side of a
    /// reconnect all carry `d73e3ed4-…` as their agent session and no lineage
    /// root at all.
    ///
    /// The ORDER is the contract. `COWORK_ROOT_ID` still wins, so a worker
    /// cowork launched goes on inheriting the root of the dispatch that started
    /// it rather than re-rooting itself on whatever agent happens to be in its
    /// environment — which is what keeps a chain a chain, and what keeps
    /// `derived` unforgeable in the way ADR 015 requires.
    ///
    /// A client with NO agent session id — a bare MCP inspector — falls through
    /// to a minted root and gets exactly the behaviour it has always had: its
    /// reconnect does not recover its work. That is a degradation rather than a
    /// regression, and it is pinned so nobody removes the fallback thinking it
    /// is dead.
    public static func derived(from host: [String: String]) -> Lineage {
        let minted = minted()
        let root = host["COWORK_ROOT_ID"].flatMap { $0.isEmpty ? nil : $0 }
            ?? AgentSessionIdentity.observed(in: host).map(root(of:))
            ?? minted.root
        let parent = host["COWORK_DISPATCH_ID"].flatMap { $0.isEmpty ? nil : $0 } ?? root
        return Lineage(parent: parent, root: root)
    }
}
