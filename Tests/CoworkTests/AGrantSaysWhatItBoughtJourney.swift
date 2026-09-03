//: @use-case:dispatch.workspace.a_grant_says_what_it_bought_and_not_only_where_it_pointed
import Foundation
import Testing

/// The journey for
/// `dispatch.workspace.a_grant_says_what_it_bought_and_not_only_where_it_pointed`.
///
/// ADR 014 clause 10 decides that a workspace grant is OBSERVABLE: a caller
/// reads back the directory AND what that directory bought. Only the first was
/// served, and a path alone reads as containment — while ADR 014 clause 3 says
/// in as many words that it is not one: *"V1 does not prevent the same-UID
/// worker from reading or writing elsewhere and does not call this a sandbox."*
///
/// **This suite is also where the change's shape was decided, and it decided it
/// by disagreeing with the unit test beside it.** The first draft had two
/// values, the second being clause 5's `tool_confined` for an endpoint grant.
/// A constructed record rendered that quite happily. The real binary refused
/// the dispatch outright:
///
/// ```
///   a workspace is the directory a WORKER is started in, and omlx/qwen starts
///   none: a model dispatch is one request to a configured host.
/// ```
///
/// Clause 5's confinement rests on ADR 010's file tools, which are NOT BUILT.
/// So `tool_confined` would have been a word for a record no dispatch can
/// produce, describing a boundary nothing enforces. It is gone, and its absence
/// is asserted here and in the unit suite so nobody re-adds it without meeting
/// that refusal.
///
/// It needs ONE STATION holding BOTH transports and it needs the real binary:
/// the endpoint refusal and the CLI grant have to come from the same running
/// server, or the comparison is between two configurations rather than two
/// transports. `endpointConfigured` writes a `[cli.local]` row beside the
/// provider row for exactly this reason.
@Suite(.serialized)
struct AGrantSaysWhatItBoughtJourney {
    private let stage: JourneyStage
    private let endpoint: StubEndpoint
    private let environment: [String: String]

    /// Conspicuous and inert. Nothing here asks a worker to touch the grant —
    /// this journey is about what cowork SAYS about the directory, not about
    /// what anybody does inside it.
    private static let answer = "GRANT-ANSWER-4c1e acknowledged"

    init() throws {
        stage = try JourneyStage()
        endpoint = try StubEndpoint(stage, named: "granting",
                                    replying: completionResponse(saying: Self.answer),
                                    servingUpTo: 3)
        try endpoint.start()
        environment = try stage.endpointConfigured(port: endpoint.port)
    }

    /// The grant both dispatches are given. The stage's own directory, so it is
    /// absolute, it exists, and it is nobody else's.
    private var grant: String { stage.root.path }

    private func ending(backend: String, workspace: Any) throws -> String {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say the word and stop", "backend": backend,
                          "workspace": workspace]) },
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": 25]) },
        ], environment: environment)
        return replies[3]?.text ?? ""
    }

    private func semanticsLine(in status: String) -> String? {
        status.split(separator: "\n")
            .first { $0.hasPrefix("workspace-semantics:") }
            .map(String.init)
    }

    @Test func `a local worker's grant is named as the starting directory it is`() throws {
        #expect(canaryIsAbsent)
        let status = try ending(backend: "local", workspace: grant)

        #expect(status.contains("workspace: \(grant)"),
                "the path is still reported: \(status.prefix(600))")
        #expect(status.contains("workspace-semantics: cwd_only"), """
        a CLI dispatch does not say what its grant bought. It is where the process started \
        and nothing stops it leaving, which is the narrower true thing a caller needs to \
        read: \(status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `an endpoint cannot hold a grant, so it is never told what one bought`() throws {
        // The finding that reshaped this whole change. ADR 014 clause 5 gives an
        // endpoint grant `tool_confined` semantics resting on ADR 010's file
        // tools — and ADR 010 is not built, so the binary refuses the dispatch
        // outright rather than accepting a directory it would do nothing with.
        //
        // A unit test over a constructed record would have happily rendered
        // `tool_confined` here and nobody would have known it was a value no
        // dispatch can carry. Only driving the real binary found that out, which
        // is the entire argument for journeys.
        #expect(canaryIsAbsent)
        #expect(endpoint.isUp, "the stub never bound its port: \(endpoint.trouble)")

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "say the word and stop", "backend": "omlx/qwen",
                          "workspace": grant]) },
        ], environment: environment)
        let refusal = try #require(replies[2]).text

        #expect(replies[2]?.isError == true, """
        an endpoint dispatch naming a workspace was ACCEPTED. Either the file tools are now \
        built — in which case this row and ADR 014 clause 5 both need revisiting — or cowork \
        has taken a directory it will do nothing with: \(refusal.prefix(400))
        """)
        #expect(refusal.contains("starts none"), """
        the refusal does not say WHY, and the why is the whole value: a workspace is where a \
        worker is started, and a model dispatch starts no worker. A caller told only "refused" \
        would go looking for a permissions problem: \(refusal.prefix(400))
        """)
        #expect(!refusal.contains("tool_confined"), """
        the refusal names a confinement this build does not implement. Nothing enforces a \
        boundary for an endpoint here: \(refusal.prefix(400))
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `the word is derived from the transport and not from the path`() throws {
        // A rule that returned `cwd_only` for anything holding a directory
        // would pass the first test against a constant. This one asks for the
        // same PATH to produce two different answers on two different routes —
        // and since an endpoint cannot hold a grant at all, the second answer
        // is a refusal rather than a second word.
        #expect(canaryIsAbsent)
        let local = try ending(backend: "local", workspace: grant)
        let none = try ending(backend: "local", workspace: NSNull())

        #expect(semanticsLine(in: local) == "workspace-semantics: cwd_only",
                "a grant on a local route buys the weaker thing, and says so")
        #expect(semanticsLine(in: none) == nil, """
        the same backend, given no directory, still named a semantics. Then the word is coming \
        from the row rather than from the grant, and it would survive the grant being removed.
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a dispatch given no directory claims no boundary at all`() throws {
        // Silence rather than a word. `unconfined` would describe an AUTHORITY
        // cowork never granted — the argument `NoDirectoryActionWasAppliedJourney`
        // already made and won — so the honest answer where nothing was granted
        // is no line.
        #expect(canaryIsAbsent)
        let status = try ending(backend: "local", workspace: NSNull())

        #expect(status.contains("workspace: none applied"),
                "the existing line is untouched: \(status.prefix(600))")
        #expect(!status.contains("workspace-semantics:"), """
        a semantics line appeared on a dispatch that was granted nothing. A boundary nobody \
        drew must not be named: \(status.prefix(600))
        """)
        #expect(canaryIsAbsent)
    }
}

//: @use-case:end dispatch.workspace.a_grant_says_what_it_bought_and_not_only_where_it_pointed
