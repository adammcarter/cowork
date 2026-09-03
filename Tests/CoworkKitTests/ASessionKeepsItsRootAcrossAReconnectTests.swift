@testable import CoworkKit
import Foundation
import Testing

/// **WHAT "SESSION" MEANS, now that a server is not one.**
///
/// `dispatch_list scope: session` filters on the lineage ROOT, and until this
/// change a top-level session had none: nothing hands a `COWORK_ROOT_ID` to the
/// first cowork in a chain, so every connection minted a root of its own. Under
/// one server per session that was invisible — a new root and a new process
/// arrived together. Under a daemon it means a `/mcp reconnect` walks away from
/// its own work: same user, same terminal, same agent, and `scope: session`
/// answers nothing.
///
/// Measured 2026-09-03: four records made by one Claude session either side of a
/// reconnect all carry the agent session `d73e3ed4-4542-4063-9c7d-de1f8c165a9d`
/// and no lineage root at all. So the agent session is the durable fact, and it
/// is what a root falls back to.
@Suite
struct ASessionKeepsItsRootAcrossAReconnectTests {

    /// The mark a top-level Claude session actually carries, and nothing else —
    /// no `COWORK_ROOT_ID`, because nothing gave it one.
    private func claudeSession(_ id: String) -> [String: String] {
        ["CLAUDE_CODE_SESSION_ID": id]
    }

    @Test func `one agent session derives one root however often it connects`() {
        let host = claudeSession("d73e3ed4-4542-4063-9c7d-de1f8c165a9d")

        let before = Lineage.derived(from: host)
        let after = Lineage.derived(from: host)

        #expect(before.root == after.root, """
            one agent session derived two different roots, so a reconnect walks away from its \
            own work: \(before.root) then \(after.root)
            """)
        // A root and not a bare id: everything downstream reads a root without
        // asking which of the three answers produced it.
        #expect(before.root == "s_d73e3ed4-4542-4063-9c7d-de1f8c165a9d")
        // With no dispatch above it, the session IS its own parent — the same
        // rule an explicit root has always kept.
        #expect(before.parent == before.root)
    }

    @Test func `two agent sessions never share a root`() {
        let one = Lineage.derived(from: claudeSession("aaaaaaaa-0000-0000-0000-000000000001"))
        let other = Lineage.derived(from: claudeSession("bbbbbbbb-0000-0000-0000-000000000002"))

        #expect(one.root != other.root, """
            two agent sessions were put in one bucket, so `scope: session` stopped separating \
            anybody
            """)
    }

    /// **THE ORDER IS THE CONTRACT.** A worker cowork launched carries its
    /// parent's `COWORK_ROOT_ID` and its own agent environment, and it must
    /// stay in its parent's chain rather than re-rooting itself on whatever
    /// agent it happens to be running under. Without this a nested cowork would
    /// leave the lineage it belongs to, which is the forgery ADR 015 exists to
    /// prevent.
    @Test func `an explicit root still outranks the agent session`() {
        var host = claudeSession("d73e3ed4-4542-4063-9c7d-de1f8c165a9d")
        host["COWORK_ROOT_ID"] = "s_original"
        host["COWORK_DISPATCH_ID"] = "d_parent"

        let derived = Lineage.derived(from: host)

        #expect(derived.root == "s_original", """
            a cowork inside a worker re-rooted itself on its host agent and left the chain that \
            launched it: \(derived.root)
            """)
        #expect(derived.parent == "d_parent")
    }

    /// The FALLBACK, pinned so nobody deletes it as dead code. A client with no
    /// agent session id — a bare MCP inspector — mints a fresh root per
    /// connection and gets exactly the behaviour it has always had. Its
    /// reconnect does not recover its work, and that is a known degradation
    /// rather than a regression.
    @Test func `a client with no agent session still mints a root of its own`() {
        let one = Lineage.derived(from: [:])
        let other = Lineage.derived(from: [:])

        #expect(one.root != other.root,
                "two clients that named no session were put in one bucket")
        #expect(one.root.hasPrefix("s_"))
    }

    /// Every provider cowork already reads a session id from, so the key is not
    /// quietly Claude-only. `SIDECAR_AGENT_*` wins where it is set, because a
    /// Sidecar-hosted agent is the one that knows which client it really is.
    @Test(arguments: [
        ("CLAUDE_CODE_SESSION_ID", "claude"),
        ("CODEX_SESSION_ID", "codex"),
        ("COPILOT_AGENT_SESSION_ID", "copilot"),
    ])
    func `each agent cowork observes carries a session across a reconnect`(
        mark: String, provider: String
    ) {
        let host = [mark: "0f7c1b6e-1111-2222-3333-444455556666"]

        let before = Lineage.derived(from: host)
        let after = Lineage.derived(from: host)

        #expect(before.root == after.root,
                "a \(provider) session lost its root across a reconnect")
        #expect(before.root == "s_0f7c1b6e-1111-2222-3333-444455556666")
    }

    /// A session id cowork refuses to normalize must not become a root, or one
    /// unusable value would put every session that carries it in one bucket.
    @Test(arguments: ["", "   ", "has:a:colon", String(repeating: "x", count: 65)])
    func `a session id cowork will not normalize never becomes a root`(id: String) {
        let one = Lineage.derived(from: claudeSession(id))
        let other = Lineage.derived(from: claudeSession(id))

        #expect(one.root != other.root, """
            a session id cowork refuses to record was used as a lineage root anyway, so every \
            session carrying it shares one bucket: \(id.debugDescription)
            """)
    }

    /// The two readings are ONE observation. A record says which agent session
    /// made it and a registry is found by the root derived from the same
    /// environment; two spellings would file a session's work under one answer
    /// and look for it under the other.
    @Test func `the root and the record's agent session are the same observation`() throws {
        let host = claudeSession("D73E3ED4-4542-4063-9C7D-DE1F8C165A9D")

        let observed = try #require(AgentSessionIdentity.observed(in: host))
        let derived = Lineage.derived(from: host)

        #expect(derived.root == "s_" + observed.nativeSessionID)
        // Normalized on both sides, so one session spelt two ways is one
        // session.
        #expect(observed.nativeSessionID == "d73e3ed4-4542-4063-9c7d-de1f8c165a9d")
        #expect(observed.providerID == "claude")
    }
}
