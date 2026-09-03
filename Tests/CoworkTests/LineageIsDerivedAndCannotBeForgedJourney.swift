//: @use-case:dispatch.start.lineage_is_derived_and_cannot_be_forged
import Foundation
import Testing

/// ADR 015 through the shipped binary: callers cannot name attribution, a
/// nested server retains its host root, and unrelated servers do not collapse
/// into one unknown bucket. The durable file is read because lineage is a
/// promise about the record itself; the worker's stdout proves the other wire.
@Suite
struct LineageIsDerivedAndCannotBeForgedJourney {
    private func station(_ suffix: String,
                         host: [String: String]) throws -> (id: String, root: String,
                                                           parent: String, spoken: String) {
        let stage = try JourneyStage()
        let worker = try stage.script("lineage-\(suffix)", """
        printf 'root=%s\n' "$COWORK_ROOT_ID"
        printf 'dispatch=%s\n' "$COWORK_DISPATCH_ID"
        """)
        var environment = try stage.configured(stage.backend("lineage", running: worker))
        environment.merge(host) { _, claimed in claimed }
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "report lineage", "backend": "lineage",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 120]) },
        ], environment: environment)
        let id = identifier(replies[2])
        let records = URL(fileURLWithPath: try #require(environment["COWORK_RECORDS"]))
        let stored = try #require(storedRecord(id, under: records),
                                  "the real binary wrote no durable record for \(id)")
        return (id, try #require(stored["root"] as? String,
                                 "the durable record reports no root"),
                try #require(stored["parent"] as? String,
                             "the durable record reports no parent"),
                spokenOnStdout(try #require(replies[3]).text))
    }

    @Test(arguments: ["parent", "root", "owner"])
    func `dispatch refuses every caller supplied attribution field by name`(field: String) throws {
        // GUARD — the dispatch tool argument allow-list in main.swift. Green in
        // the shipped build; proved by temporarily admitting `parent` there.
        let stage = try JourneyStage()
        let worker = try stage.script("refusal-\(field)", "exit 0")
        let environment = try stage.configured(stage.backend("worker", running: worker))
        let reply = try #require(try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "must be refused", "backend": "worker",
                          "workspace": NSNull(), field: "forged"] as [String: Any]) },
        ], environment: environment)[2])

        #expect(reply.isError, "`\(field)` was accepted as dispatch attribution: \(reply.text)")
        #expect(reply.text.contains(field),
                "the refusal did not name the attribution field: \(reply.text)")
    }

    @Test func `a nested worker sees the original root and its record reports the same lineage`() throws {
        // DRIVER — composition root → Dispatcher → Guardian → real worker and
        // durable store. The 120-second wait is an ARRIVAL bound, never a speed
        // assertion; scheduler delay changes no claim this test makes.
        let run = try station("nested", host: [
            "COWORK_DISPATCH_ID": "d_parent", "COWORK_ROOT_ID": "s_original",
        ])

        #expect(run.root == "s_original" && run.parent == "d_parent",
                "the server did not record the host-derived pair: root=\(run.root), parent=\(run.parent)")
        #expect(run.spoken.contains("root=\(run.root)"),
                "the worker and its record disagree about the root: \(run.spoken)")
        #expect(run.spoken.contains("dispatch=\(run.id)"),
                "the worker does not carry this dispatch's own identifier: \(run.spoken)")
    }

    @Test func `a server with a root and no dispatch above it is its own parent`() throws {
        // DRIVER — the real composition root, with the host HALF marked: a root
        // this server was handed, and no dispatch above it. That is what a
        // person running cowork by hand inside a session that already has a root
        // produces, and it is the only shape in which the parent's fallback can
        // be observed at all. The two cases either side of it are blind to it:
        // with both marks set the fallback never fires, and with both empty the
        // root cowork minted and the root the fallback would reach for are the
        // same value.
        //
        // The fallback has exactly one honest destination — the root this
        // server is actually part of. A build that reached for a second,
        // freshly minted root instead would file the dispatch under a server
        // nobody can find, and the record would name a lineage that leads
        // nowhere while looking perfectly well-formed.
        let run = try station("half-marked", host: [
            "COWORK_DISPATCH_ID": "", "COWORK_ROOT_ID": "s_original",
        ])

        #expect(run.root == "s_original",
                "the root the host supplied was not kept: root=\(run.root)")
        #expect(run.parent == "s_original", """
        a dispatch with no dispatch above it was filed under \(run.parent) rather than under the \
        root it was given. An unknown host session is its OWN parent; a second minted identity \
        is a pointer to a server that has never existed: root=\(run.root), parent=\(run.parent)
        """)
        #expect(run.spoken.contains("root=s_original"),
                "and the worker was handed a different root from the one recorded: \(run.spoken)")
    }

    /// **UNRELATED means a different AGENT SESSION, not a different process.**
    ///
    /// It used to mean the same thing, because a cowork server WAS a session:
    /// two processes with no marks were two sessions, and each minted a root.
    /// Under a daemon that is no longer true — one agent session starts and
    /// restarts cowork, and a `/mcp reconnect` is one of those restarts — so a
    /// root now falls back to the agent session before it falls back to minting.
    /// Two invocations that name the same agent are two connections of ONE
    /// session and share its root, which is what stops a reconnect walking away
    /// from its own work.
    ///
    /// What this row still pins is the thing that must never change: two
    /// genuinely unrelated servers are never grouped together. So each side
    /// names an agent session of its own, and the roots must still differ.
    @Test func `unrelated server processes never share one unknown root`() throws {
        // DRIVER — the real composition root. Two invocations from two
        // different agent sessions, so each derives its own root.
        let first = try station("unknown-one", host: [
            "COWORK_DISPATCH_ID": "", "COWORK_ROOT_ID": "",
            "CLAUDE_CODE_SESSION_ID": "11111111-1111-1111-1111-111111111111",
        ])
        let second = try station("unknown-two", host: [
            "COWORK_DISPATCH_ID": "", "COWORK_ROOT_ID": "",
            "CLAUDE_CODE_SESSION_ID": "22222222-2222-2222-2222-222222222222",
        ])

        #expect(first.root.hasPrefix("s_") && first.root.count > 2
                    && second.root.hasPrefix("s_") && second.root.count > 2,
                "one of the real servers did not mint a server root: \(first.root), \(second.root)")
        #expect(first.root != second.root,
                "two unrelated server processes were grouped under \(first.root)")
        #expect(first.parent == first.root && second.parent == second.root,
                "an unknown host session must be its own parent")
    }
}
//: @use-case:end dispatch.start.lineage_is_derived_and_cannot_be_forged
