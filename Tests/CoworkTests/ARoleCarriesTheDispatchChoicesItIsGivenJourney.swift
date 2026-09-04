import Foundation
import Testing

/// ADR 016 clause 12 and ADR 025 clause 8, on the third road.
///
/// > *"Standing instructions ([ADR 025]) and worktree provisioning and teardown
/// > ([ADR 027]) are arguments to `dispatch`, `follow_up`, and role tools."*
///
/// The role tool DECLARES both, and has since roles were served. What nothing
/// established is whether declaring them does anything.
///
/// ```
///   role_review(brief:…, backend:…, workspace:…, standing:…, teardown:…)
///        │
///        │  performed() → chosen() → dispatcher.dispatch(standing:teardown:)
///        ▼
///   the WORKER reads the carrier          the DIRECTORY is reclaimed
/// ```
///
/// **A schema property list is not this claim.** The one existing assertion
/// that touches `standing` on a role
/// (`ARoleIsServedAsItsOwnToolJourney`, "declares its slots beside the dispatch
/// choices") reads the key names out of `tools/list`. It catches deleting the
/// property from the schema and nothing else: a build that advertised
/// `standing`, accepted it, and then dropped it on the floor between
/// `performed` and the dispatcher satisfies it perfectly — and that build is
/// exactly the silent partial delivery ADR 025 exists to forbid, reached by the
/// one road the earlier journeys never drove.
///
/// So every arm here reads the answer OFF THE WORKER or OFF THE FILESYSTEM: the
/// bytes at the carrier, the argv the process really got, the directory that is
/// or is not still there. What cowork returned to the caller is never the
/// evidence for what the worker received.
@Suite
struct ARoleCarriesTheDispatchChoicesItIsGivenJourney {
    private let stage: JourneyStage
    private let workspaces: URL

    init() throws {
        stage = try JourneyStage()
        workspaces = URL(fileURLWithPath: stage.path("dispatches"))
            .appendingPathComponent("workspaces", isDirectory: true)
    }

    /// A role with one required slot. Small on purpose: the template is not what
    /// is under test here, the road beside it is.
    private static let review = """
    name = "review"
    description = "Review a target against a shared brief."

    [[slot]]
    name = "brief"
    description = "The shared brief every reviewer gets."
    ---
    You are reviewing.

    Brief:
    {brief}
    """

    private func role(_ file: String, _ text: String) throws {
        let directory = URL(fileURLWithPath: stage.path("roles"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try text.write(to: directory.appendingPathComponent(file), atomically: true,
                       encoding: .utf8)
    }

    /// Invoke a role tool with whatever arguments are named, and wait for the
    /// dispatch it started.
    ///
    /// Written out rather than borrowed from `standingDispatch`, which calls
    /// `dispatch`: a helper that could only reach the core tool could not
    /// measure the road this journey is about.
    private func invoked(_ tool: String, _ arguments: [String: Any],
                         in environment: [String: String],
                         waitingSeconds: Int = 20)
        throws -> (reply: [String: Any], status: String) {
        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, tool, arguments) },
            { replies in .call(id: 3, "dispatch_wait", ["id": identifier(replies[2]),
                                               "timeout_seconds": waitingSeconds]) },
        ], environment: environment)
        let reply = replies[2] ?? [:]
        return (reply, reply.isError ? "" : (replies[3]?.text ?? ""))
    }

    /// The task the role composes from `brief: "be exact"`, so an assertion can
    /// tell "the worker got the rendered task" from "the worker got something".
    private static let rendered = """
    You are reviewing.

    Brief:
    be exact
    """

    /// The worker's argv as raw bytes, one argument per line, exactly as it
    /// printed them.
    ///
    /// Read here rather than through `StandingWitness.argv`, which splits on
    /// newlines and drops the empty ones: a rendered task has a BLANK LINE in
    /// it, so that reader turns one multi-line argument into three and cannot
    /// answer "was the whole composed task the first argument" at all. The
    /// reader is right for the journeys it was written for and wrong for this
    /// one, and a claim about verbatim delivery cannot be made through a lossy
    /// reading.
    private func rawArgv(of name: String) -> String {
        (try? String(contentsOfFile: stage.path("\(name)-argv"), encoding: .utf8)) ?? ""
    }

    // MARK: Standing — the golden arm

    @Test func `hands a role-dispatched worker exactly the prose the call supplied`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        try role("review.role", Self.review)
        let environment = try stage.configured(
            stage.standingBackend("worker", running: try stage.standingWorker("carried")))

        let called = try invoked("role_review",
                                 ["intent": "a journey dispatch", "brief": "be exact", "backend": "worker",
                                  "workspace": NSNull(), "standing": conspicuousProse],
                                 in: environment)

        #expect(!called.reply.isError, """
            the role tool refused `standing`, which ADR 016 clause 12 names as one of its own \
            arguments: \(called.reply.text)
            """)
        let witness = stage.witness("carried")
        #expect(witness.ran, "no worker ran at all, so nothing here measures a delivery")
        #expect(rawArgv(of: "carried").hasPrefix(Self.rendered + "\n"), """
            the worker's FIRST argument is not the task the role composed, so this run is not \
            the role road at all: \(rawArgv(of: "carried"))
            """)
        #expect(!witness.carrier.isEmpty, """
            the role-dispatched worker was handed NO carrier path, so the prose the caller sent \
            reached it through nothing. The argument was accepted and dropped — a true \
            acknowledgement about work done without the rules: \(witness.summary)
            """)
        #expect(witness.prose == Data(conspicuousProse.utf8), """
            VERBATIM or not at all (ADR 025 clause 2). What the worker read at the carrier must \
            be the bytes this call sent, to the last one: \
            \(witness.prose.map { String(decoding: $0, as: UTF8.self) } ?? "nothing was written")
            """)
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `starts a role's worker with no carrier when the call names no prose`() throws {
        // The other half, and the one a wrong fix breaks: `standing` is
        // OPTIONAL on a role tool exactly as it is on `dispatch`. A build that
        // gave every role dispatch a carrier would satisfy the arm above while
        // inventing rules nobody sent.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        try role("review.role", Self.review)
        let environment = try stage.configured(
            stage.standingBackend("worker", running: try stage.standingWorker("unruled")))

        let called = try invoked("role_review",
                                 ["intent": "a journey dispatch", "brief": "be exact", "backend": "worker",
                                  "workspace": NSNull()],
                                 in: environment)

        #expect(!called.reply.isError, "the plain role call was refused: \(called.reply.text)")
        let witness = stage.witness("unruled")
        #expect(witness.ran, "no worker ran at all: \(witness.summary)")
        #expect(witness.carrier.isEmpty, """
            a role call that named no prose was given a carrier anyway, so the worker is reading \
            rules nobody chose: \(witness.summary)
            """)
        #expect(witness.prose == nil, "and there is nothing at it to read: \(witness.summary)")
        #expect(!coworkStates("standing.requested", in: called.status),
                "and the record does not claim rules were requested: \(called.status)")
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    // MARK: Standing — the same refusals, by the same names

    @Test func `refuses a role dispatch to an unwired row by name, before any launch`() throws {
        // ADR 025 clause 2 on the role road. A caller who read `role_review`'s
        // schema and sent the argument it advertises must meet the SAME
        // diagnostic `dispatch` gives them — and it must arrive before the
        // spawn, because for an argv backend the spawn IS the disclosure.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        try role("review.role", Self.review)
        let environment = try stage.configured(
            stage.unwiredBackend("worker", running: try stage.standingWorker("unwired")))

        let called = try invoked("role_review",
                                 ["intent": "a journey dispatch", "brief": "be exact", "backend": "worker",
                                  "workspace": NSNull(), "standing": conspicuousProse],
                                 in: environment)

        #expect(called.reply.isError, """
            a row declaring no standing mechanism ran the role's task anyway, with the rules the \
            caller believed applied silently dropped: \(called.reply.text)
            """)
        #expect(called.reply.text.contains("cli.standing-not-wired"), """
            and refused BY NAME, in the same words `dispatch` uses, so a caller who arrived \
            through a role is not sent to another tool's documentation: \(called.reply.text)
            """)
        #expect(!stage.witness("unwired").ran, """
            the refusal happened before the launch. A build that spawned the user's agent and \
            then refused has already run it, and no later refusal takes that back
            """)
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    @Test func `refuses role prose that instructs nothing rather than launching without it`()
        throws {
        // An empty string is not an absent argument: one is a caller saying
        // nothing, the other is prose with no instruction in it. Read one as the
        // other on this road and a role tool would decide, in the transport,
        // that a caller who sent nothing meant to send something.
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        try role("review.role", Self.review)
        let environment = try stage.configured(
            stage.standingBackend("worker", running: try stage.standingWorker("empty")))

        let called = try invoked("role_review",
                                 ["intent": "a journey dispatch", "brief": "be exact", "backend": "worker",
                                  "workspace": NSNull(), "standing": ""],
                                 in: environment)

        #expect(called.reply.isError,
                "an empty rule set was carried as though it were rules: \(called.reply.text)")
        #expect(called.reply.text.contains("standing.empty"),
                "refused by the same name `dispatch` uses for it: \(called.reply.text)")
        #expect(!stage.witness("empty").ran, "and before any worker started")
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    // MARK: A role that carries its OWN standing (ADR 013 clause 1, amended)

    /// A role whose rules are every-turn rules, which is what plan_follower is
    /// made of. Its standing is deliberately different bytes from anything a
    /// caller sends here, so "the worker got SOME prose" and "the worker got
    /// THE ROLE's prose" cannot be confused.
    private static let ruled = """
    name = "ruled"
    description = "Work a plan, re-reading it before every step."
    standing = "ROLE RULES — \(standingSentinel) — re-read the plan before every step\\n"

    [[slot]]
    name = "brief"
    description = "The shared brief every worker gets."
    ---
    Work the plan.

    Brief:
    {brief}
    """

    private static let roleProse =
        "ROLE RULES — \(standingSentinel) — re-read the plan before every step\n"

    @Test func `hands the worker the role's OWN standing when the role declares it`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        try role("ruled.role", Self.ruled)
        let environment = try stage.configured(
            stage.standingBackend("worker", running: try stage.standingWorker("ruled")))

        let called = try invoked("role_ruled",
                                 ["intent": "a journey dispatch", "brief": "be exact", "backend": "worker",
                                  "workspace": NSNull()],
                                 in: environment)

        #expect(!called.reply.isError, """
            a role declaring its own standing was refused rather than served. ADR 013 clause 1 \
            no longer forbids the key: \(called.reply.text)
            """)
        let witness = stage.witness("ruled")
        #expect(witness.ran, "no worker ran at all: \(witness.summary)")
        #expect(witness.prose == Data(Self.roleProse.utf8), """
            the role's own rules did not reach the worker verbatim. A template body applies on \
            the FIRST turn only, so a role whose rules fade is a role that cannot state its own \
            operating rules at all: \
            \(witness.prose.map { String(decoding: $0, as: UTF8.self) } ?? "nothing was written")
            """)
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    /// **The ambiguity, refused rather than resolved.**
    ///
    /// Two sets of every-turn rules can contradict each other, and there is no
    /// reading of a merge that tells the caller which one won. Concatenating
    /// invents a precedence nobody chose; picking one silently hides a rule
    /// somebody believes is in force. Cowork refuses everywhere else it is asked
    /// to guess a choice, and this is the same shape.
    @Test func `refuses a caller's standing when the role declares its own, by name`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        try role("ruled.role", Self.ruled)
        let environment = try stage.configured(
            stage.standingBackend("worker", running: try stage.standingWorker("clash")))

        let called = try invoked("role_ruled",
                                 ["intent": "a journey dispatch", "brief": "be exact", "backend": "worker",
                                  "workspace": NSNull(), "standing": conspicuousProse],
                                 in: environment)

        #expect(called.reply.isError, """
            two sets of every-turn rules were accepted at once, so the worker is running under \
            some merge of them that nobody chose and nothing records: \(called.reply.text)
            """)
        #expect(called.reply.text.contains("role.standing-already-declared"), """
            and refused BY NAME, so the caller learns the role already carries rules rather than \
            that something went wrong: \(called.reply.text)
            """)
        #expect(!stage.witness("clash").ran,
                "and before any worker started, because a launch is not taken back")
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    /// The tool list tells the truth BEFORE the call: a role carrying its own
    /// rules does not advertise an argument it will refuse.
    @Test func `omits standing from the schema of a role that carries its own`() throws {
        try role("ruled.role", Self.ruled)
        try role("review.role", Self.review)
        let listed = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .request(id: 2, method: "tools/list") },
        ], environment: try stage.configured(
            stage.standingBackend("worker", running: try stage.standingWorker("schema"))))[2] ?? [:]

        let ruled = try #require(listed.tool("role_ruled"))
        let ruledProperties = (ruled["inputSchema"] as? [String: Any])
            .flatMap { $0["properties"] as? [String: Any] }?.keys.sorted() ?? []
        #expect(ruledProperties == ["backend", "brief", "effort", "intent", "interactive", "tags",
                                    "teardown", "tool_servers", "workspace"],
                """
                a role that carries its own rules still advertised `standing`, so a caller reads \
                a schema offering something the call will refuse: \(ruledProperties)
                """)
        #expect((ruled["description"] as? String ?? "").contains("its own standing"), """
            and the description says so, because the tool list is where a caller decides: \
            \(ruled["description"] ?? "")
            """)

        // The role WITHOUT its own rules is untouched: the argument is omitted
        // for the role that would refuse it, never for roles at large.
        let plain = try #require(listed.tool("role_review"))
        let plainProperties = (plain["inputSchema"] as? [String: Any])
            .flatMap { $0["properties"] as? [String: Any] }?.keys.sorted() ?? []
        #expect(plainProperties.contains("standing"), """
            a role declaring no rules of its own must still take the caller's: \(plainProperties)
            """)
    }

    /// Clause 6 is inspectability, and the amendment gives it something new to
    /// inspect: prose the role's AUTHOR wrote now reaches the worker on every
    /// turn, so the dispatcher has to be able to read it before the work starts.
    @Test func `shows the caller the role's rendered standing before the work runs`() throws {
        #expect(nothingWasInterpreted, theCanaryWasAlreadyThere)
        try role("ruled.role", Self.ruled)
        let environment = try stage.configured(
            stage.standingBackend("worker", running: try stage.standingWorker("shown")))

        let called = try invoked("role_ruled",
                                 ["intent": "a journey dispatch", "brief": "be exact", "backend": "worker",
                                  "workspace": NSNull()],
                                 in: environment)

        let shown = called.reply.text.components(separatedBy: "--- standing ---\n").last ?? ""
        #expect(shown.hasPrefix(Self.roleProse), """
            the reply never showed the rules the role is about to impose. A role's standing that \
            only the worker can see is exactly the smuggled instruction the prohibition existed \
            to prevent: \(called.reply.text)
            """)
        #expect(fact("role", in: called.reply.text) == "ruled", """
            and it is still attributed to the role that carries it: \(called.reply.text)
            """)
        #expect(fact("role-digest", in: called.reply.text)?.hasPrefix("sha256:") == true, """
            with the digest that survives the file changing: \(called.reply.text)
            """)
        #expect(nothingWasInterpreted, theCanaryWasCreated)
    }

    // MARK: Teardown — the other argument clause 12 names

    @Test func `runs a role dispatch's declared teardown and reclaims its directory`() throws {
        #expect(canaryIsAbsent)
        try role("review.role", Self.review)
        let marker = stage.path("hook-ran")
        let hook = URL(fileURLWithPath: stage.path("probe.sh"))
        try """
        #!/bin/bash
        if [ -d "$1" ]; then echo dir-present > \(marker); else echo dir-absent > \(marker); fi
        """.write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: hook.path)
        let environment = try stage.configured("""
        [cli.worker]
        executable = "/bin/pwd"
        args = []
        task_delivery = "stdin_raw"
        verdict = "exit_code"

        """)

        // `drain` is the synchronisation: cowork awaits its tracked teardowns on
        // the way out, so once the process has exited every reclaim has run.
        let outcome = try drain([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "role_review",
                         ["intent": "a journey dispatch", "brief": "be exact", "backend": "worker",
                          "workspace": "provisioned",
                          "teardown": ["command": [hook.path, "{workspace}"]]]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": dispatched(replies, at: 2), "timeout_seconds": 20]) },
        ], environment: environment)

        let accepted = try #require(outcome.replies[2])
        #expect(!accepted.isError, """
            the role tool refused `teardown`, which ADR 016 clause 12 names as one of its own \
            arguments alongside `dispatch`: \(accepted.text)
            """)
        let id = identifier(accepted)
        #expect(fact("state", in: try #require(outcome.replies[3]).text) == "succeeded")

        let spoken = (try? String(contentsOfFile: marker, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(spoken == "dir-present", """
            the caller's hook never ran, or ran after its directory was gone. A `teardown` a \
            role tool accepts and does not carry is an argument that means nothing — marker: \
            \(spoken ?? "never written")
            """)
        #expect(!FileManager.default.fileExists(
                    atPath: workspaces.appendingPathComponent(id).path),
                "the provisioned directory the role dispatch was given is still there")

        // Off the DURABLE record, read by a second process, because that is what
        // makes the fact a settlement rather than a live frame.
        let read = try ask([.initialize, .initialized, .call(id: 2, "dispatch_status", ["id": id])],
                           environment: environment)
        let status = try #require(read[2]).text
        #expect(status.contains("teardown-hook-exit: 0"), "\(status)")
        #expect(status.contains("teardown-reclaim: removed"), "\(status)")
        #expect(fact("role", in: status) == "review", """
            and it is still recognisably the role's dispatch, so this teardown belongs to the \
            road under test: \(status)
            """)
        #expect(canaryIsAbsent)
    }
}
