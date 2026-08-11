//: @use-case:capabilities.narrowing_to_one_backend_is_a_closed_vocabulary
import Foundation
import Testing

/// The journey for `capabilities.narrowing_to_one_backend_is_a_closed_vocabulary`.
///
/// `list` settled the analogous question the other way and the answers
/// legitimately differ, because the two vocabularies are different kinds of
/// thing:
///
/// ```
///   list(backend:)          HISTORY. A name that matches nothing may simply
///                           never have been dispatched to, so an empty page
///                           is an honest answer.
///
///   capabilities(backend:)  the CONFIGURATION — accepted ∪ rejected, in the
///                           snapshot this server holds. CLOSED. A name
///                           outside it cannot mean "none yet"; it can only
///                           mean the caller asked about something that does
///                           not exist, and an empty answer would conceal the
///                           typo.
/// ```
///
/// So an unknown name is REFUSED by name — `unknownBackend` — and a name the
/// configuration REJECTED still gets its row, because it is in the vocabulary:
/// the row is exactly where the caller finds out why they cannot use it.
@Suite
struct NarrowingCapabilitiesToOneBackendJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private func configured() throws -> [String: String] {
        let agent = URL(fileURLWithPath: stage.path("present-agent"))
        try "#!/bin/sh\nprintf 'CAPABILITY JOURNEY: never started by a look\\n'\n"
            .write(to: agent, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: agent.path)
        return try stage.configured("""
        [cli.present]
        executable = "\(agent.path)"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.unbuildable]
        executable = "/bin/sh"
        args = ["-c", "true"]
        task_delivery = "stdin_json_stream_user"

        [provider.omlx]
        base_url = "http://127.0.0.1:1"
        kind = "anthropic"
        """)
    }

    @Test func `narrows to exactly the backend that was asked about`() throws {
        let answer = try capabilityAnswer(from: try configured(), backend: "present")

        #expect(!answer.isError, "\(answer.raw)")
        #expect(answer.backends == ["present"],
                "a narrowed answer carries one row and no neighbours: \(answer.raw)")
    }

    @Test func `returns an admitted stream-json backend's row rather than pretending it is missing`() throws {
        // The name is in the user's own file. Answering `unknownBackend` here
        // would deny something they can see, and answering nothing at all would
        // look identical to a typo.
        let answer = try capabilityAnswer(from: try configured(), backend: "unbuildable")

        #expect(!answer.isError, "a configured name is not an unknown one: \(answer.raw)")
        #expect(answer.backends == ["unbuildable"])
        #expect(answer.row("unbuildable")?["configuration-admission"] == "accepted")
    }

    @Test func `answers about an endpoint by name too`() throws {
        let answer = try capabilityAnswer(from: try configured(), backend: "omlx")

        #expect(answer.backends == ["omlx"], "\(answer.raw)")
    }

    @Test func `contacts only the endpoint named by the narrowing`() throws {
        let contactStage = try JourneyStage()
        let a = try StubEndpoint(
            contactStage, named: "narrow-a",
            replying: httpResponse(200, "OK", body: #"{"ignored":"a"}"#))
        try a.start()
        defer { a.stop() }
        let b = try StubEndpoint(
            contactStage, named: "narrow-b",
            replying: httpResponse(200, "OK", body: #"{"ignored":"b"}"#))
        try b.start()
        defer { b.stop() }

        var environment = try contactStage.catalogueConfigured(
            contactStage.providerRow("a", port: a.port, credential: "env:CAPABILITY_KEY_A")
                + contactStage.providerRow("b", port: b.port, credential: "env:CAPABILITY_KEY_B"))
        environment["CAPABILITY_KEY_A"] = "CAPABILITY-SECRET-A"
        environment["CAPABILITY_KEY_B"] = "CAPABILITY-SECRET-B"

        let answer = try capabilityAnswer(from: environment, backend: "a")
        let row = try #require(answer.row("a"), "\(answer.raw.prefix(600))")

        try #require(row["reachability"] == "reachable", "\(row.fields)")
        #expect(answer.backends == ["a"])
        #expect(a.request.count == 1, "\(a.request.summary)")
        #expect(a.request["Authorization"] == "Bearer CAPABILITY-SECRET-A",
                "\(a.request.summary)")
        #expect(b.request.count == 0, "\(b.request.summary)")
        #expect(b.isUp, "the narrowed-away endpoint's connection was consumed")
        #expect(!b.request.raw.contains("CAPABILITY-SECRET-A"), "\(b.request.summary)")
    }

    @Test(arguments: ["Present", "present ", "presen", "nothing-like-it", ""])
    func `refuses a name the snapshot does not hold`(name: String) throws {
        // Including the near misses, because those are what a typo actually
        // looks like — and an empty answer for one of them is the failure this
        // refusal exists to prevent.
        let answer = try capabilityAnswer(from: try configured(), backend: name)

        #expect(answer.isError, "`\(name)` was answered rather than refused: \(answer.raw)")
        #expect(answer.raw.contains("unknownBackend"), """
            refused BY NAME, so a caller can branch without reading English: \
            \(answer.raw)
            """)
        #expect(answer.rows.isEmpty, "\(answer.raw)")
    }
}
//: @use-case:end capabilities.narrowing_to_one_backend_is_a_closed_vocabulary
