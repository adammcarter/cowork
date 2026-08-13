//: @use-case:capabilities.a_caller_can_see_every_configured_backend_before_dispatching
import Foundation
import Testing

/// The journey for
/// `capabilities.a_caller_can_see_every_configured_backend_before_dispatching`.
///
/// The sixth of ADR 016's ten tools, and the first that answers a question
/// asked BEFORE any work is dispatched: which backends can I send work to, and
/// what is actually known about each.
///
/// **It looks; it does not run.** A CLI row is inspected without launching its
/// image. An endpoint row gets one bounded GET to its read-only models path — a
/// live observation and never a dispatch or a harmless run.
///
/// ```
///   configuration-admission:     accepted | rejected(reason)      the READER's verdict,
///                                                        reported verbatim
///   launch-preflight:  candidate            the FILESYSTEM's,
///                    | unavailable(reason)               about the frozen
///                    | not_applicable                    absolute pathname
///                    | not_performed(configuration_rejected)
/// ```
///
/// `candidate` is the honest ceiling: macOS can still refuse an
/// executable file for a no-exec mount, a malformed image, a missing
/// interpreter or Gatekeeper quarantine, and a look sees none of it.
///
/// The "does not run" half is proven and not asserted: every executable in the
/// fixture is a working script that leaves a sentinel, so a build that probed
/// would be caught by the suite rather than believed.
@Suite
struct CapabilitiesLooksAndDoesNotRunJourney {
    private let stage: JourneyStage
    private let records: URL
    private let sentinel: URL

    init() throws {
        stage = try JourneyStage()
        records = URL(fileURLWithPath: stage.path("dispatches"))
        sentinel = URL(fileURLWithPath: stage.path("sentinel"))
    }

    /// A backend whose executable WORKS — and says so, permanently, if anything
    /// ever starts it.
    private func loudExecutable(_ name: String) throws -> String {
        let file = URL(fileURLWithPath: stage.path(name))
        try """
        #!/bin/sh
        printf 'CAPABILITY JOURNEY: a capability look started a worker\\n'
        : > '\(sentinel.path)'
        """.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: file.path)
        return file.path
    }

    private func configured(provider: String = """
        [provider.omlx]
        base_url = "http://127.0.0.1:1"
        kind = "anthropic"
        """) throws -> [String: String] {
        try stage.configured("""
        [cli.present]
        executable = "\(try loudExecutable("present-agent"))"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.absent]
        executable = "\(stage.path("no-such-directory/agent"))"
        args = ["{task}"]
        task_delivery = "argv"

        [cli.bare]
        executable = "sh"
        args = ["-c", "true", "{task}"]
        task_delivery = "argv"

        [cli.unbuildable]
        executable = "/bin/sh"
        args = ["-c", "true"]
        task_delivery = "stdin_json_stream_user"

        [cli.refused]
        executable = "./agent-somewhere-relative"
        args = ["{task}"]
        task_delivery = "argv"

        \(provider)
        """)
    }

    /// Every backend name the fixture above configures, accepted and rejected
    /// alike — the vocabulary the answer is measured against.
    private let configuredBackends = ["absent", "bare", "omlx", "present", "refused", "unbuildable"]

    // MARK: What comes back

    @Test func `answers one row for every backend the snapshot holds`() throws {
        // PRESENCE, not shape. Every other test here reaches for a row by name
        // and asserts what is IN it, and every one of them passes on an answer
        // that quietly dropped some other row — which is exactly how a build
        // that deleted every configuration-rejected backend from this tool went
        // unnoticed. The rule the row promises is that the vocabulary is the
        // WHOLE snapshot, so the assertion has to be about which rows exist.
        let answer = try capabilityAnswer(from: try configured())

        #expect(!answer.isError, "the tool is not served: \(answer.raw)")
        #expect(answer.backends.sorted() == configuredBackends,
                "the vocabulary is the whole snapshot — accepted AND rejected: \(answer.raw)")
        // And the count, so a build that answered one row TWICE could not make
        // the set match while the answer is still wrong.
        #expect(answer.rows.count == configuredBackends.count, """
            \(configuredBackends.count) backends are configured and the answer carries \
            \(answer.rows.count) rows: \(answer.raw)
            """)

        // The rejected row is named on its own rather than left to the set
        // comparison, because it is the one a build has a reason to drop: it is
        // the row whose launch pathname was never frozen, and the loop that
        // renders it is separate from the one that renders the accepted rows.
        let refused = try #require(answer.row("refused"), """
            no row for the configuration-rejected backend. A caller reading this tool to find \
            out what it can dispatch to is told `refused` does not exist, rather than that it \
            exists and will not run — and the typo that caused the rejection is invisible: \
            \(answer.raw)
            """)
        #expect(refused["configuration-admission"] == "rejected", """
            the fixture's rejected backend came back accepted, so this test no longer measures \
            the rejected-row path at all: \(refused.fields)
            """)
    }

    @Test func `keeps the spelling somebody wrote beside the pathname it was frozen to`()
        throws
    {
        // Both, and neither substituted for the other: the spelling is what a
        // person recognises in their own file, and the absolute pathname is
        // what a dispatch will actually be given. A row showing only one of
        // them cannot answer "why is this not the command I meant?".
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("bare"), "\(answer.raw)")
        #expect(row.display("configured-executable") == "sh",
                "the row keeps what the configuration says, for diagnostics")
        #expect(row.display("launch-path") == "/bin/sh",
                """
                    and the reviewed CHILD path is what resolved it — not the server's \
                    environment, and not a Homebrew prefix
                    """)
    }

    @Test func `hands back a name a caller can dispatch to, not only one to read`() throws {
        // The naming audit's first finding, and the hole was functional rather
        // than cosmetic. `backend-display` is escaped, framed presentation
        // text: a name carrying a backslash renders transformed, and a caller
        // copying it into `dispatch(backend:)` would name something else.
        // `list` could send a caller to `status` for exact values; there is no
        // such record here, because the entire point of this tool is that no
        // dispatch has happened yet. A tool for CHOOSING a backend that cannot
        // hand back a usable name has not done its job.
        let environment = try configured()
        let answer = try capabilityAnswer(from: environment)

        let row = try #require(answer.row("present"), "\(answer.raw)")
        let identifier = try #require(row["backend-id"], """
            no exact identifier on the row: the only name here is rendered text \
            nobody can safely dispatch to: \(answer.raw)
            """)
        #expect(identifier == "present", "the identifier is the configuration's own key")

        // And it round-trips: the name the row hands out is the name the tool
        // itself accepts, which is the whole claim.
        let narrowed = try capabilityAnswer(from: environment, backend: identifier)
        #expect(!narrowed.isError, "the identifier this tool handed out was not one it accepts")
        #expect(narrowed.backends == ["present"], "\(narrowed.raw)")
    }

    @Test func `states what it looked at and what it cannot know`() throws {
        let environment = try configured()
        let frozen = try loudExecutable("present-agent")
        let answer = try capabilityAnswer(from: environment)

        let row = try #require(answer.row("present"), "\(answer.raw)")
        #expect(row["transport"] == "cli")
        #expect(row["configuration-admission"] == "accepted")
        #expect(row["launch-preflight"] == "candidate",
                "a stat cannot establish a launch, and this is the word that says so")
        #expect(row["launch-preflight-basis"] == "filesystem_check",
                "the row states its evidence basis rather than leaving it to be assumed")
        #expect(row["reachability"] == "not_applicable",
                "a CLI backend is not contacted, so `not_checked` would be about nothing")
        #expect(row.display("launch-path") == frozen,
                "the row is about the pathname frozen in the snapshot")
    }

    @Test func `names the file that is not there`() throws {
        // The case people actually hit, and the whole value of the feature.
        let answer = try capabilityAnswer(from: try configured())

        let row = try #require(answer.row("absent"), "\(answer.raw)")
        #expect(row["configuration-admission"] == "accepted",
                "the reader stood behind this row; the filesystem is a separate fact")
        let preflight = try #require(row["launch-preflight"])
        #expect(preflight.hasPrefix("unavailable"),
                "an absent file is not a candidate: \(preflight)")
        #expect(preflight.contains("absent"),
                "and the reason is named, not left to be guessed: \(preflight)")
    }

    // MARK: The half that is proven rather than asserted

    @Test func `starts nothing, records nothing, and leaves nothing behind`() throws {
        #expect(canaryIsAbsent)
        let endpoint = try StubEndpoint(
            stage, named: "capability-look-once",
            replying: httpResponse(200, "OK", body: #"{"ignored":true}"#))
        try endpoint.start()
        defer { endpoint.stop() }

        let answer = try capabilityAnswer(
            from: try configured(provider: stage.providerRow("omlx", port: endpoint.port)))

        #expect(!answer.isError)
        let endpointRow = try #require(answer.row("omlx"), "\(answer.raw.prefix(600))")
        try #require(endpointRow["reachability"] == "reachable", "\(endpointRow.fields)")
        #expect(endpoint.request.count == 1, "\(endpoint.request.summary)")
        #expect(!FileManager.default.fileExists(atPath: sentinel.path),
                "a capability look started a worker rather than making an HTTP observation")
        #expect(dispatchDirectories(under: records).isEmpty,
                "a look wrote a dispatch record, so it was not a look")
        #expect(canaryIsAbsent)
    }

    @Test func `performs the promised observations on every call rather than serving a cache`()
        throws
    {
        let endpoint = try StubEndpoint(
            stage, named: "capability-look-fresh",
            replying: httpResponse(200, "OK", body: #"{"ignored":true}"#),
            servingUpTo: 2)
        try endpoint.start()
        defer { endpoint.stop() }
        let environment = try configured(
            provider: stage.providerRow("omlx", port: endpoint.port))
        let first = try capabilityAnswer(from: environment)
        let second = try capabilityAnswer(from: environment)

        #expect(first.backends.sorted() == second.backends.sorted())
        #expect(first.row("present")?["launch-preflight"]
            == second.row("present")?["launch-preflight"],
                "each call performs the promised point-in-time look")
        let firstEndpoint = try #require(first.row("omlx"), "\(first.raw.prefix(600))")
        try #require(firstEndpoint["reachability"] == "reachable", "\(firstEndpoint.fields)")
        #expect(second.row("omlx")?["reachability"] == "reachable")
        #expect(endpoint.request.count == 2, "\(endpoint.request.summary)")
        #expect(isUTCReachabilityInstant(firstEndpoint["reachability-observed-at"]))
        #expect(isUTCReachabilityInstant(second.row("omlx")?["reachability-observed-at"]))
    }
}
//: @use-case:end capabilities.a_caller_can_see_every_configured_backend_before_dispatching
