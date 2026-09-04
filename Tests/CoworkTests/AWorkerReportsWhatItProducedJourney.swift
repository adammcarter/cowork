import Foundation
import Testing

/// The journey for `dispatch.lifecycle.a_worker_reports_how_it_went_and_what_it_produced`.
///
/// **Every worker here is a REAL MCP CLIENT talking to cowork's own worker
/// surface**, over the same stdio a real one uses, started the way a real one is
/// — by the worker, as one of its own servers, inheriting the environment cowork
/// wrote. Nothing below constructs a statement or a record: the shell script
/// speaks JSON-RPC to `cowork worker`, and everything asserted is read back
/// through `dispatch_wait` from a second process's point of view.
///
/// That matters because the unit suites cannot see the wire. A build that
/// declared the tool and never wired it, or wired it and never read the channel
/// back, passes every test in `CoworkKitTests` and fails here.
///
/// The three rules this suite exists to hold:
///
/// ```
///   finish RECORDS, it does not END      the worker runs on afterwards, and
///                                        says so on its own stdout
///   a declared success is WEIGHED        against how the process really stopped
///   what it produced REACHES THE CALLER  on the reply they already read
/// ```
@Suite
struct AWorkerReportsWhatItProducedJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// A worker that drives cowork's worker surface and then carries on.
    ///
    /// **One request, one response, and it waits for each — because a client
    /// that does not is not a client.** The first draft piped every call at once
    /// and then waited for the statement to land. That was wrong twice. It races
    /// the server's own reading, so a spike measured three calls piped with no
    /// wait producing an empty reply and an empty journal; and where two calls
    /// are meant to be a FIRST and a SECOND, firing both at once makes "first"
    /// mean whichever the server happened to handle first. Under a full parallel
    /// suite run that lost the race, and the journey read it as cowork keeping
    /// the wrong statement. It was the harness.
    ///
    /// So the block posts a call and blocks until that call's id comes back in
    /// the server's log, exactly as a real client blocks on its reply. Holding
    /// stdin open across all of it is what keeps the server alive; the LAST wait
    /// returning is what proves the worker is still running after `finish`, in
    /// its own process, with lines left to write.
    ///
    /// The worker log is copied onto stdout at the end, so the tool's own
    /// replies land in the dispatch transcript and a journey can read what the
    /// worker was told.
    private func worker(calling calls: [String], thenExiting status: Int = 0,
                        named name: String) throws -> String {
        let binary = try coworkBinary().path
        let log = stage.path("\(name)-worker.log")
        let posted = calls.enumerated()
            .map { "  post '\($0.element)' \(Self.firstCallID + $0.offset)" }
            .joined(separator: "\n")
        return """
        # Post one call and block until its reply lands, the way a client does.
        # Ten seconds is the ceiling; a reply that has not come by then is a
        # failure to report rather than one to wait out.
        post() {
          printf '%s\\n' "$1"
          waited=0
          while ! grep -q '"id":'"$2"',' "\(log)" 2>/dev/null && [ $waited -lt 200 ]; do
            sleep 0.05
            waited=$((waited + 1))
          done
        }

        {
          printf '%s\\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":\
        {"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"worker",\
        "version":"1"}}}'
          printf '%s\\n' '{"jsonrpc":"2.0","method":"notifications/initialized"}'
        \(posted)
        } | "\(binary)" worker > "\(log)" 2>&1

        # THE LINE AFTER FINISH. Reaching it at all is the claim: the tool
        # recorded what the worker said and left the process alone.
        printf 'the worker is still running after finish\\n'
        cat "\(log)"
        exit \(status)
        """
    }

    /// One `tools/call` for `finish`, on one line.
    ///
    /// A RAW string throughout, and every continuation is `\#` rather than `\`.
    /// The first draft concatenated two raw literals and the `"#` delimiter ate
    /// the quote before it, so every call went onto the wire with `""arguments"`
    /// — and cowork's parse error was the only thing that said so.
    /// The id of the first `finish` call. Ids two and below belong to the
    /// handshake, and each further call takes the next one so a reply can be
    /// waited for by name.
    private static let firstCallID = 3

    private func finishing(id: Int = firstCallID, _ arguments: String) -> String {
        #"""
        {"jsonrpc":"2.0","id":\#(id),"method":"tools/call",\#
        "params":{"name":"finish","arguments":\#(arguments)}}
        """#
    }

    private func ending(of worker: String, named name: String) throws -> String {
        let environment = try stage.configured(
            stage.backend(name, running: try stage.script(name, worker)))
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "build the parser",
                          "backend": name, "workspace": NSNull()]) },
            // Sixty rather than the twenty most journeys take. Every worker
            // here spawns a SECOND cowork process to talk to, so this suite is
            // the heaviest in the repository — measured under a full parallel
            // run, one arm was still queued at thirty seconds and the wait
            // returned a dispatch with no verdict yet, which reads exactly like
            // a dispatch whose report was lost.
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 60]) },
        ], environment: environment)
        return try #require(replies[3]).text
    }

    // MARK: A worker reports, and cowork still owns the ending

    @Test func `a worker that reports success ends succeeded, on its own word`() throws {
        let status = try ending(
            of: try worker(calling: [finishing(#"""
            {"outcome":"succeeded","summary":"wrote the parser and its tests",\#
            "deliverables":[{"name":"Sources/Parser.swift",\#
            "detail":"the recursive-descent parser"},\#
            {"name":"branch parse-it","detail":"pushed, 4 commits"}]}
            """#)], named: "reporter"),
            named: "reporter")

        #expect(status.contains("state: succeeded"))
        #expect(status.contains("verdict: succeeded (declared)"), """
        worth more than an exit code. A build that handed out the tool and never read the \
        channel back reports `succeeded (exit_code_only)` here and nothing else changes
        """)
        #expect(status.contains("diagnostic: declared.succeeded"))
        #expect(status.contains("diagnostic: reason=wrote the parser and its tests"))
    }

    @Test func `what the worker produced reaches the caller on the reply it already reads`()
        throws {
        let status = try ending(
            of: try worker(calling: [finishing(#"""
            {"outcome":"succeeded","summary":"wrote the parser and its tests",\#
            "deliverables":[{"name":"Sources/Parser.swift",\#
            "detail":"the recursive-descent parser"},\#
            {"name":"branch parse-it","detail":"pushed, 4 commits"}]}
            """#)], named: "producer"),
            named: "producer")

        #expect(status.contains("deliverable: Sources/Parser.swift"))
        #expect(status.contains("deliverable-detail: the recursive-descent parser"))
        #expect(status.contains("deliverable: branch parse-it"))
        #expect(status.contains("deliverable-detail: pushed, 4 commits"))
    }

    @Test func `finish records and does not end, so the worker runs on past it`() throws {
        let status = try ending(
            of: try worker(calling: [finishing(#"""
            {"outcome":"succeeded","summary":"done","deliverables":[]}
            """#)], named: "continuer"),
            named: "continuer")

        #expect(spokenOnStdout(status).contains("the worker is still running after finish"), """
        THE WHOLE CONSTRAINT. Exactly one owner writes an ending and it is the station \
        (ADR 018 clauses 4 and 5); a worker that could terminate itself by saying it had \
        would be a second claimant with the best possible view of its own case
        """)
        #expect(spokenOnStdout(status).contains("THIS DID NOT END YOUR PROCESS"),
                "and the worker was told so in the reply, not left to find out")
    }

    // MARK: A declared ending is weighed, never believed over the process

    @Test func `a worker that reports failure ends failed, though its shell exited zero`() throws {
        let status = try ending(
            of: try worker(calling: [finishing(#"""
            {"outcome":"failed","summary":"the approach does not work","deliverables":[]}
            """#)], named: "honest"),
            named: "honest")

        #expect(status.contains("state: failed"), """
        a worker saying its own work failed is better evidence than a shell that exited \
        tidily around it
        """)
        #expect(status.contains("verdict: failed (declared)"))
    }

    @Test func `a reported success cannot hide a nonzero exit`() throws {
        let status = try ending(
            of: try worker(calling: [finishing(#"""
            {"outcome":"succeeded","summary":"it all went beautifully","deliverables":[]}
            """#)], thenExiting: 3, named: "optimist"),
            named: "optimist")

        #expect(status.contains("state: failed"), "the two witnesses disagree")
        #expect(status.contains("diagnostic: declare.contradiction"),
                "and the disagreement is NAMED rather than resolved in the worker's favour")
        #expect(status.contains("diagnostic: exit=3"))
    }

    // MARK: One statement per dispatch, and the bounds

    @Test func `a second finish is refused by name and the first still stands`() throws {
        let status = try ending(
            of: try worker(calling: [
                finishing(#"{"outcome":"succeeded","summary":"the first word","deliverables":[]}"#),
                finishing(id: Self.firstCallID + 1,
                          #"{"outcome":"failed","summary":"no, the second","deliverables":[]}"#),
            ], named: "twice"),
            named: "twice")

        #expect(status.contains("diagnostic: reason=the first word"),
                "an ending is not revised by its own author")
        #expect(spokenOnStdout(status).contains("finish.already_declared"),
                "and the worker was told why, by name")
    }

    @Test func `a list past the bound is refused by name rather than trimmed`() throws {
        let tooMany = (0...32).map { #"{"name":"thing \#($0)","detail":"one of very many"}"# }
            .joined(separator: ",")
        let status = try ending(
            of: try worker(calling: [finishing(#"""
            {"outcome":"succeeded","summary":"made a great many things",\#
            "deliverables":[\#(tooMany)]}
            """#)], named: "prolific"),
            named: "prolific")

        #expect(spokenOnStdout(status).contains("declare.too-many-deliverables"), """
        REFUSED BY NAME. A truncated list reads exactly like a complete one, so a worker \
        would be told it reported things nobody will ever see
        """)
        #expect(status.contains("state: succeeded"), "the exit code decided it")
        #expect(status.contains("(exit_code_only)"),
                "nothing was recorded, and the reply says that is all the verdict is worth")
        #expect(!status.contains("deliverable:"), "and nothing partial was kept")
    }
}
