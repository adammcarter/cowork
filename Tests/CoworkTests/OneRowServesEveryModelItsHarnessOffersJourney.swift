//: @use-case:dispatch.model.one_row_serves_every_model_its_harness_offers
import Foundation
import Testing

/// The three shapes the user's own file actually holds, each with the model
/// taken out of its name and put in `model_args`.
///
/// The design's acceptance list asks for "the exact final argv of every collapsed
/// row — zen, omlx, codex — proven by driving the real binary, not by reading the
/// array", and a unit assertion about contiguity is not that. So each row is
/// dispatched for real and the WORKER's own record of its argv is compared
/// element by element.
///
/// Every one runs `/bin/sh`. Nothing here runs `opencode` or `codex`: a subagent
/// that runs `opencode` raises a modal Xcode permission dialog that wedges every
/// Xcode MCP call for the session, and what is under test is the array cowork
/// built rather than what a harness makes of it.
///
/// At file scope so the `@Test(arguments:)` attribute can name it, and destructured
/// into five SEPARATE parameters — a single tuple parameter never matches arity,
/// and the test then silently reports "no result", which reads as a pass.
private let collapsedRows: [(row: String, delivery: String, flag: String,
                             prefix: String, positional: Bool)] = [
    // zen — opencode's shape. The task is a positional, so the model flag lands
    // AFTER it. That is the one thing about this design that could have been
    // quietly wrong, so it was measured rather than assumed: real opencode
    // answered `opencode run "What is 17*23?" -m opencode/ling-3.0-tiny-free`
    // with 391 on 2026-08-09.
    (row: "zen", delivery: "argv", flag: "-m", prefix: "opencode/", positional: true),
    // omlx — the same shape with a bare model and no confining prefix. The design
    // is explicit that the prefix is the row author's choice and never cowork's
    // guarantee, so both spellings have to work.
    (row: "omlx", delivery: "argv", flag: "-m", prefix: "", positional: true),
    // codex — the task travels on stdin, so its argv has NO positional at all.
    // This is the row a build substituting inside the delivery switch skips.
    (row: "codex", delivery: "stdin_raw", flag: "-m", prefix: "", positional: false),
]

/// The journey for `dispatch.model.one_row_serves_every_model_its_harness_offers`.
///
/// The whole slice, driven through the real binary: ONE `[cli.*]` row, dispatched
/// twice naming two different models, reaching a real worker twice.
///
/// ```
///   BEFORE                            AFTER
///   ──────                            ─────
///   [cli.zen-big-pickle]              [cli.zen]
///   [cli.zen-ling-3-tiny]                model_args = ["-m", "opencode/{model}"]
///   [cli.zen-mimo-v2-5]                      │
///   [cli.zen-longcat-2]                      └── zen/big-pickle
///   [cli.zen-laguna-s-2-1]                        zen/ling-3.0-tiny-free
///   [cli.zen-deepseek-v4-flash]                   zen/…
///   [cli.zen-nemotron-3-ultra]
/// ```
///
/// **A unit test cannot see a wire that is not there.** The unit suites pin the
/// route, the refusals, the rendering and the record; every one of them proves
/// one component alone, and two shipped bugs in this repository passed a green
/// suite that way. What only a real process can answer is whether the model
/// cowork substituted is the model a worker was actually handed, and how many
/// arguments it counted when it got there.
///
/// `/bin/sh` workers throughout, for two recorded reasons: `/usr/bin/python3`'s
/// xcrun shim injects `SDKROOT` and `CPATH` into a child, which produced a false
/// positive against the environment allow-list once already — and a subagent
/// that runs `opencode` raises a modal Xcode permission dialog that wedges every
/// Xcode MCP call for the whole session. Nothing here runs a real harness.
///
/// Every payload is conspicuous and inert, and the canary is checked before and
/// after each arm: nothing in this file creates it, and the point is to notice
/// an escape rather than to stage one.
@Suite
struct OneRowServesEveryModelItsHarnessOffersJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private static let subject = "ONE ROW, EVERY MODEL"

    /// Where a worker writes down every argument it was handed.
    ///
    /// A refusal that leaves this file ABSENT is a refusal that happened before
    /// the launch, and `list` coming back empty is not the same claim: a build
    /// that spawned the worker and then refused would still have run the user's
    /// agent.
    private var argvLog: String { stage.path("argv.log") }

    /// A worker that finds the model it was given, records its whole argv, and
    /// answers with one JSON object carrying both the model and a continuation
    /// handle.
    ///
    /// It SCANS for the flag rather than reading a fixed position, deliberately:
    /// the design fixes that `model_args` appends after `args` and does not fix
    /// which conditional array comes first, so a fixture reading `$2` would pin
    /// an ordering nobody decided and fail a correct build for it.
    private func worker(issuing handle: String) -> String {
        """
        printf 'count=%s\\n' "$#" >&2
        model=""
        resumed=""
        previous=""
        for argument in "$@"; do
          case "$previous" in
            -m) model="$argument" ;;
            --resume) resumed="$argument" ;;
          esac
          previous="$argument"
          printf '%s\\n' "$argument" >> '\(argvLog)'
        done
        printf '{"session_id":"%s","model":"%s","resumed":"%s","note":"%s"}\\n' '\(handle)' "$model" "$resumed" '\(Self.subject)'
        """
    }

    /// One row, `model_args` and all, in whichever delivery is asked for.
    ///
    /// `opencode/{model}` rather than a bare `{model}`, because that prefix is
    /// the mechanism the design is FOR — it is the row author's own confinement
    /// of a caller-supplied value, and a whole-element token could not express
    /// it at all.
    private func world(delivery: String = "argv", continuing: Bool = false) throws
        -> [String: String]
    {
        let script = try stage.script("harness", worker(issuing: "H-MODEL-1"))
        var row = """
        [cli.harness]
        executable = "/bin/sh"
        args = \(delivery == "argv" ? "[\"\(script)\", \"{task}\"]" : "[\"\(script)\"]")
        task_delivery = "\(delivery)"
        model_args = ["-m", "opencode/{model}"]

        """
        if continuing {
            row += """
            continuation_field = "session_id"
            resume_args = ["--resume", "{resume}"]

            """
        }
        // A second row with no model mechanism at all, so every refusal has
        // something to offer as an alternative and no arm reads the same by
        // accident.
        row += """
        [cli.plain]
        executable = "/bin/sh"
        args = ["\(script)", "{task}"]
        task_delivery = "argv"

        """
        return try stage.configured(row)
    }

    /// What the worker said it was handed, out of the JSON it printed.
    private func modelHandedToTheWorker(_ status: String) -> String? {
        guard let line = spokenOnStdout(status).split(separator: "\n").first,
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
              let table = object as? [String: Any] else { return nil }
        return table["model"] as? String
    }

    private var argvSeen: [String] {
        guard let bytes = FileManager.default.contents(atPath: argvLog) else { return [] }
        return String(decoding: bytes, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    // MARK: The exact final argv of the three rows that collapse

    @Test(arguments: collapsedRows)
    func `each collapsed row hands its worker exactly the argv the row declares`(
        row: String, delivery: String, flag: String, prefix: String, positional: Bool
    ) throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let script = try stage.script(row, worker(issuing: "H-\(row)"))
        let task = "\(Self.subject): \(row)"
        let environment = try stage.configured("""
        [cli.\(row)]
        executable = "/bin/sh"
        args = \(positional ? "[\"\(script)\", \"run\", \"{task}\"]" : "[\"\(script)\", \"exec\"]")
        task_delivery = "\(delivery)"
        model_args = ["\(flag)", "\(prefix){model}"]

        """)

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": "\(row)/tiny-1", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        _ = try #require(replies[3])

        // Element for element, in order — not "contains", not "adjacent". The
        // worker wrote down what it was handed, so this is the array a
        // `posix_spawn` actually received.
        let expected = (positional ? ["run", task] : ["exec"]) + [flag, "\(prefix)tiny-1"]

        #expect(argvSeen == expected, """
            the `\(row)` row's final argv is not what its declaration says it should be. This is \
            the shape a real harness has to accept, and the model flag's position relative to a \
            positional task is the part that was measured rather than assumed. \
            Wanted \(expected), got \(argvSeen)
            """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    // MARK: One row, two models

    @Test func `one row serves two different models, and each worker gets the one it was sent`()
        throws
    {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "\(Self.subject): alpha", "backend": "harness/big-pickle",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "\(Self.subject): beta",
                          "backend": "harness/ling-3.0-tiny-free", "workspace": NSNull()]) },
            { replies in .call(id: 5, "dispatch_wait",
                               ["id": identifier(replies[4]), "timeout_seconds": 20]) },
        ], environment: environment)

        let alpha = try #require(replies[3]).text
        let beta = try #require(replies[5]).text

        #expect(modelHandedToTheWorker(alpha) == "opencode/big-pickle", """
            the first worker was not handed the model that dispatch named. This is the whole \
            slice: one row, and the model comes from the caller. What it said: \(alpha)
            """)
        #expect(modelHandedToTheWorker(beta) == "opencode/ling-3.0-tiny-free", """
            the second worker, against the SAME row, was not handed the second model. A build \
            that baked the first dispatch's model into the row would pass the assertion above \
            and fail here: \(beta)
            """)
        #expect(modelHandedToTheWorker(alpha) != modelHandedToTheWorker(beta),
                "both dispatches ran the same model, so one row still serves exactly one")
        #expect(alpha.contains("count=3"), """
            three arguments were expected — the script, the task, and one flag-and-value pair \
            appended after them — and the count moved, so a boundary did: \(alpha)
            """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    /// A row that CAN take a model is not PINNED to one.
    ///
    /// This asserted a refusal until 2026-09-03, and the refusal was the reason
    /// rows stayed model-specific: declaring `model_args` cost a row its bare
    /// dispatch, so a row that wanted a model at dispatch time had to be baked
    /// to a single one. Six codex rows differing in two values were what that
    /// cost looked like in a real configuration.
    ///
    /// **The measured bug it was written for is still pinned here, and it is
    /// the load-bearing half.** Spiked 2026-08-09 against the real binary: a
    /// `[cli.zen]` carrying `{model}`, dispatched as `zen`, spawned a worker
    /// holding `-m opencode/{model}` VERBATIM. What stops that now is not a
    /// refusal but the invocation itself — the model arguments are appended
    /// only when there IS a model — so the worker runs with the argv the row
    /// declared and the harness picks its own default, exactly as it does for a
    /// row that declares no `model_args` at all.
    ///
    /// A refusal after a spawn would have taken nothing back, and neither would
    /// a token reaching a worker. So the argv file is still what this reads.
    @Test func `a bare dispatch to a model aware row runs on the harness default`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "\(Self.subject): bare", "backend": "harness",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
            { replies in .call(id: 4, "dispatch_status", ["id": dispatched(replies, at: 2)]) },
        ], environment: environment)
        let reply = try #require(replies[2])

        #expect(!reply.isError, """
            a row that takes its model at dispatch time may be dispatched without one: the \
            harness chooses, exactly as it does for a row declaring no model mechanism at \
            all. \(reply.text)
            """)
        #expect(!argvSeen.isEmpty, "the worker did not run at all: \(argvSeen)")
        #expect(!argvSeen.contains { $0.contains("{model}") }, """
            THE 2026-08-09 BUG. A worker was handed the token itself, so it ran under a model \
            literally called `{model}`. Nothing downstream can take that back. \(argvSeen)
            """)
        #expect(!argvSeen.contains("-m"), """
            and no flag arrived with nothing behind it, which would have the harness read the \
            next argument as its model. \(argvSeen)
            """)

        let settled = try #require(replies[4]).text
        #expect(fact("model", in: settled) == nil, """
            cowork records no model where the caller named none. Inventing one here would be \
            a record saying a caller chose something they never said. \(settled)
            """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `a model named against a row that takes none starts nothing either`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "\(Self.subject): unwanted model", "backend": "plain/anything",
                          "workspace": NSNull()]) },
        ], environment: environment)
        let reply = try #require(replies[2])

        #expect(reply.isError, """
            a model was accepted by a row that has nowhere to put one, so it was dropped and \
            whatever that row was baked with ran instead: \(reply.text)
            """)
        #expect(argvSeen.isEmpty, "a worker ran for a dispatch that had to be refused: \(argvSeen)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    // MARK: The delivery the argv branch skips

    @Test func `a row whose task travels on stdin gets its model too`() throws {
        // Read from the source, and it is the failure a plausible implementation
        // makes silently: `Invocation.building` substitutes `{task}` INSIDE the
        // delivery switch, and the `stdin_raw` branch takes the argv exactly as
        // declared. A `{model}` substituted in the argv branch is skipped here —
        // and codex, one of the three rows the user actually asked for, is a
        // `stdin_raw` row.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world(delivery: "stdin_raw")

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": "\(Self.subject): on stdin", "backend": "harness/big-pickle",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": identifier(replies[2]), "timeout_seconds": 20]) },
        ], environment: environment)
        let status = try #require(replies[3]).text

        #expect(modelHandedToTheWorker(status) == "opencode/big-pickle", """
            a stdin_raw worker was not handed the model. What it got instead is the shape of the \
            bug: \(status)
            """)
        #expect(!argvSeen.contains("opencode/{model}"), """
            the token reached the worker verbatim, which is exactly what happens when model \
            substitution lives inside the delivery switch: \(argvSeen)
            """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    // MARK: The route and the model survive the process that wrote them

    @Test func `a model dispatch is followed up against the same model after a restart`() throws {
        // The record keeps WHICH ROUTE was taken and WHICH MODEL ran, decided
        // once at dispatch and never derived again — and the only way to see
        // that is across a process boundary. `drain` ends each session by
        // closing the pipe and waiting, so the follow-up below is a DIFFERENT
        // cowork reading a settled record off the disk, holding nothing but the
        // file.
        //
        // Re-splitting the stored name would happen to produce the same answer
        // while this configuration is unchanged, which is precisely why the
        // model has to arrive at the worker: `zen/big-pickle` re-split gives a
        // model, and a route read back gives THE model.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world(continuing: true)

        let first = try dispatchedAndSettled(task: "\(Self.subject): first turn",
                                             backend: "harness/big-pickle", in: environment)
        #expect(modelHandedToTheWorker(first.status) == "opencode/big-pickle",
                "the predecessor did not run the model it named: \(first.status)")

        let next = try followedUp(first.id, task: "\(Self.subject): second turn",
                                  in: environment)

        #expect(!next.reply.isError, """
            a model-CLI dispatch succeeded and then could not be followed up. The worker ran, the \
            handle was kept, and `follow_up` does its own resolution — which is where a \
            model-CLI route is neither a row name nor a provider: \(next.reply.text)
            """)
        #expect(modelHandedToTheWorker(next.status) == "opencode/big-pickle", """
            the follow-up launched a different model from the one the predecessor ran, or none at \
            all. It is re-derived from the RECORD and never from today's default: \(next.status)
            """)
        #expect(spokenOnStdout(next.status).contains(#""resumed":"H-MODEL-1""#), """
            and the worker reports that it was handed no continuation handle, so this is a fresh \
            conversation wearing a lineage pointer. The worker's own words rather than cowork's, \
            because only the worker can say what reached its argv: \(next.status)
            """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.model.one_row_serves_every_model_its_harness_offers
