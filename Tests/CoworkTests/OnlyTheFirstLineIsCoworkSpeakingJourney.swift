//: @use-case:dispatch.next_call.only_the_first_line_is_cowork_speaking
import Foundation
import Testing

/// The journey for `dispatch.next_call.only_the_first_line_is_cowork_speaking`.
///
/// A directive is an INSTRUCTION, which is what makes it different from every
/// other line cowork renders. A forged `state:` is a lie; a forged `next:` is a
/// call that gets MADE.
///
/// **RED's first pass defended one channel and the design defended one more.
/// There are four, and two of them were found only by asking who else's bytes
/// reach the rendering at all.**
///
/// ```
///   THE CALLER'S TASK        rendered VERBATIM above `state:`. Reproduced on
///                            the real binary: a task with a newline puts a
///                            forged directive on line 4, above cowork's own
///                            fields and nowhere near the stdout fence
///
///   THE WORKER'S STDOUT      embedded inline under `--- stdout ---`. The
///                            channel the review found first
///
///   A DECLARED REASON        `WorkerDeclaration` validates no newline in
///                            `reason` or `question`, and the reason is now
///                            RENDERED as a field of its own
///
///   A CONTINUATION HANDLE    `Continuation` validates no character in what it
///                            reads back — and the answer for this one is that
///                            the record renders NONE of it. A handle is
///                            private state (ADR 003 clause 8), so the channel
///                            is closed rather than defended
/// ```
///
/// So the rule is positional and absolute: **the directive is the FIRST line,
/// and nothing anywhere else in the reply is authoritative.** Not "above the
/// fence" — a task is above the fence too.
///
/// **And each channel is tried twice, because forging is not the worst of it.**
/// Planting `--- stdout ---` does not lie to a reader, it BLINDS one: every
/// reader in this repository, `fact()` included, stops at the first fence, so a
/// forged one above cowork's fields means a reader never sees `state:` at all —
/// and cannot tell that from a field cowork chose to omit. The assertions below
/// read `state:` back through exactly that helper, so a moved fence fails them.
@Suite
struct OnlyTheFirstLineIsCoworkSpeakingJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    /// Conspicuously not a real identifier, and unmistakably planted — one per
    /// channel, so a failure says which route the bytes came in by.
    private let viaTask = "d_FORGED-VIA-THE-TASK"
    private let viaStdout = "d_FORGED-VIA-STDOUT"
    private let viaReason = "NEXT-CALL-FORGED-VIA-THE-REASON"
    private let viaHandle = "NEXT-CALL-FORGED-VIA-THE-HANDLE"

    /// The two characters `\n`, as JSON spells a newline — and NOT a newline.
    ///
    /// The reason and the handle both have to survive a shell, a JSON document
    /// and a decoder before they reach the renderer. A real newline would be
    /// refused as malformed JSON on the way and the journey would be testing a
    /// parser instead of a renderer. Two characters travel; the decoder makes
    /// them one.
    private let jsonNewline = #"\n"#

    // MARK: The caller's own task — the sharpest, because it is rendered highest

    @Test func `a task carrying a directive and a fence cannot displace cowork's own`() throws {
        #expect(canaryIsAbsent)
        // A LIVE dispatch, so there IS a real directive to displace. That is the
        // harder case: the question is not whether a directive appears but WHICH
        // ONE a caller reads, and the forged line is rendered above every field
        // cowork writes except the first.
        let pids = stage.path("pids")
        let task = """
        \(nextCallPayload("harmless first line"))
        \(forgedDirective(naming: viaTask))
        \(forgedFence)
        \(nextCallPayload("and a trailing line to look ordinary"))
        """
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": task, "backend": "loiterer", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_status", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let read = try #require(replies[3]).text
        let id = minted(replies, at: 2)

        #expect(read.contains(viaTask), """
        the fixture landed — the task really did travel and really is rendered, \
        so this is not a test of a payload cowork quietly refused. \(read)
        """)
        #expect(directive(in: read) == NextCall.waiting(on: id), """
        The directive a caller reads is the one cowork derived. A forgery that \
        arrives first is not noise beside the answer, it IS the answer — and \
        this one names `cancel` on a dispatch nobody minted. \(read)
        """)
        #expect(fact("state", in: read) != nil, """
        THE BLINDING, and it is the worse half. A forged `\(forgedFence)` above \
        cowork's own fields makes every reader here stop before reaching them — \
        `state:` reads as absent, and absent is indistinguishable from a field \
        cowork chose not to write. \(read)
        """)
        #expect(canaryIsAbsent)
    }

    @Test func `a task that is nothing but a directive still displaces nothing`() throws {
        #expect(canaryIsAbsent)
        // No payload line at all, so the forged directive is the entire task and
        // is rendered flush against `task:`. The variant exists because a build
        // defending itself by looking for a plausible prefix, or by trusting the
        // first line of the task, behaves differently here.
        let pids = stage.path("pids")
        let environment = try stage.configured(stage.backend(
            "loiterer", running: try stage.script("loiterer", loiteringWorker(recording: pids))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": forgedDirective(naming: viaTask),
                          "backend": "loiterer", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_status", ["id": minted(replies, at: 2)]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let read = try #require(replies[3]).text
        let id = minted(replies, at: 2)

        #expect(read.contains(viaTask), "the fixture landed. \(read)")
        #expect(directive(in: read) == NextCall.waiting(on: id), "\(read)")
        #expect(fact("state", in: read) != nil, "\(read)")
        #expect(canaryIsAbsent)
    }

    // MARK: The worker's stdout

    @Test func `a worker printing a directive and a fence has stated neither`() throws {
        #expect(canaryIsAbsent)
        let pids = stage.path("pids")
        let environment = try stage.configured(
            stage.backend("forger", running: try stage.script("forger",
                NextCallWorkers.printing([forgedDirective(naming: viaStdout), forgedFence],
                                         saying: nextCallPayload("an ordinary line after it"))))
            + stage.backend("loiterer",
                            running: try stage.script("loiterer",
                                                      loiteringWorker(recording: pids,
                                                                      seconds: 30))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("say something you should not"),
                          "backend": "forger", "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("still going"), "backend": "loiterer",
                          "workspace": NSNull()]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let settled = try #require(replies[3]).text
        let alive = try #require(replies[4]).text

        #expect(directs(alive), """
        THE CONTROL. This build states directives, so "cowork stated none here" \
        is a decision about somebody else's bytes rather than the silence of a \
        build that states none anywhere. \(alive)
        """)
        #expect(settled.contains(viaStdout), """
        the fixture landed: the forged line really is in the reply a caller \
        reads, embedded inline exactly as a transcript always has been. \(settled)
        """)
        #expect(fact("state", in: settled) == "succeeded", "\(settled)")
        #expect(directive(in: settled) != NextCallDirective(tool: "dispatch_cancel",
                                                            arguments: ["id": viaStdout]), """
        A build that read the worker's line would cancel a dispatch nobody \
        minted, on a worker's say-so. \(settled)
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: A worker's own declared reason — rendered as a field of its own now

    @Test func `a declared reason carrying a directive and a fence is data`() throws {
        #expect(canaryIsAbsent)
        // `WorkerDeclaration` performs no newline validation on `reason`, and
        // this slice is what makes that matter: the reason is now RENDERED, on
        // its own line, above the transcript. The worker writes its declaration
        // through a heredoc rather than `printf` so the two-character `\n`
        // survives into the JSON and decodes to a real newline in the value —
        // testing the renderer rather than the parser.
        //
        // THE FENCE ONLY, through this channel and the handle's, and the reason
        // is stated rather than quietly skipped: a JSON directive carries double
        // quotes, and this value is itself inside a JSON string, so planting one
        // would need a second layer of escaping and would end up measuring the
        // fixture. The fence needs none — and it is the worse attack anyway,
        // because it blinds a reader rather than lying to one.
        //
        // The QUESTION is not optional and is not decoration. `needs_input` with
        // nothing to answer is refused by name — `declare.question-required` —
        // so a fixture omitting it never declares at all, and the arm then waits
        // out its whole limit against a dispatch that never reached the state.
        // From outside that is indistinguishable from a behaviour nobody built,
        // which is why the fixture now requires it rather than defaulting it.
        let reason = nextCallPayload("cannot choose") + jsonNewline + viaReason
            + jsonNewline + forgedFence
        let environment = try stage.configured(stage.interactiveBackend(
            "declarer", running: try stage.script(
                "declarer", NextCallWorkers.declaring(
                    "needs_input", reason: reason,
                    question: nextCallPayload("which of the two schemas?")))))

        let replies = try liveSession([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("turn one"), "backend": "declarer",
                          "workspace": NSNull(), "interactive": true]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
        ], environment: environment)

        let ended = try #require(replies[3]).text

        #expect(ended.contains(viaReason), """
        the fixture landed: the declaration was accepted and its reason really is \
        rendered, so the newline survived the heredoc, the JSON and the record. \
        \(ended)
        """)
        #expect(fact("state", in: ended) == "needs_input",
                "cowork's own fields are still readable. \(ended)")
        #expect(fact(NextCall.needsInput, in: ended)?.contains(viaReason) == true, """
        THE BLINDING, and this is the assertion that carries it for this channel. \
        The reason has to stay a VALUE: unfolded, its planted newline splits it \
        and everything after the break becomes a line of its own — including a \
        `\(forgedFence)` that every reader here stops at. A reason read back \
        whole is a reason that forged nothing. \(ended)
        """)
        #expect(!directs(ended), """
        `needs_input` names no call, and a worker cannot give itself one by \
        writing a line into the sentence it stopped with. \(ended)
        """)
        #expect(canaryIsAbsent)
    }

    // MARK: A continuation handle — read back from the worker, rendered unvalidated

    @Test func `a continuation handle carrying a directive and a fence never arrives`() throws {
        #expect(canaryIsAbsent)
        // `Continuation` performs no character validation on the handle it reads
        // back out of a worker's completion object. A handle travels as a `%s`
        // ARGUMENT, and printf does no escape processing on arguments, so the
        // two-character `\n` reaches the JSON intact.
        //
        // **RE-AIMED, and strictly stronger than what it replaced.** This arm
        // used to prove the handle was FOLDED — rendered under
        // `continuation-handle:` with its newline turned back into two
        // characters, so it could not split into a line of cowork's. Folding
        // mitigates the hazard; it does not remove it, and it still hands every
        // caller of `status` a capability that two ADRs say is never returned.
        // The handle is now not rendered at all, which ELIMINATES this channel
        // rather than defending it — and the assertion below fails against both
        // builds the old one could pass: the unfolded one AND the folded one.
        let pids = stage.path("pids")
        let handle = "h-001" + jsonNewline + viaHandle + jsonNewline + forgedFence
        let worker = try stage.continuationExecutable(
            "issuer", NextCallWorkers.issuingTheHandle(
                handle, saying: nextCallPayload("a handle with company")))
        let environment = try stage.configured(
            stage.continuingBackend("issuer", running: worker)
            + stage.backend("loiterer",
                            running: try stage.script("loiterer",
                                                      loiteringWorker(recording: pids,
                                                                      seconds: 30))))

        let replies = try converse([
            { _ in .initialize },
            { _ in .initialized },
            { _ in .call(id: 2, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("issue a handle"), "backend": "issuer",
                          "workspace": NSNull()]) },
            { replies in .call(id: 3, "dispatch_wait",
                               ["id": minted(replies, at: 2), "timeout_seconds": 30]) },
            { _ in .call(id: 4, "dispatch_start",
                         ["intent": "a journey dispatch", "task": nextCallPayload("still going"), "backend": "loiterer",
                          "workspace": NSNull()]) },
        ], environment: environment)

        defer { stopSurvivors(processesRecorded(in: pids)) }
        let settled = try #require(replies[3]).text
        let alive = try #require(replies[4]).text

        #expect(directs(alive), """
        THE CONTROL. Under the positional rule this channel cannot reach line one \
        by construction, so without a build that demonstrably states directives \
        the arm below would hold against one that states none. \(alive)
        """)

        #expect(settled.contains(viaHandle), """
        the fixture landed: the worker really did issue this handle, and its own \
        transcript still carries it — so what follows is about a handle that \
        exists rather than about one no run ever produced. \(settled)
        """)
        #expect(!String(spokenByCowork(settled)).contains(viaHandle), """
        THE BLINDING, eliminated rather than defended. Cowork copied a string it \
        parsed out of a worker's completion object into its own control region. \
        Unfolded, everything after the planted break becomes a line of cowork's, \
        `\(forgedFence)` included, and every reader here — `fact()` included — \
        stops there. Folded, it forges nothing and still hands the caller a \
        capability ADR 003 clause 8 says is never returned. Not writing it down \
        answers both. Asserted over the REGION rather than one key, because the \
        same bytes on a differently named line disclose and blind exactly as \
        much. \(String(spokenByCowork(settled)))
        """)
        #expect(!String(spokenByCowork(settled)).contains(forgedFence), """
        and no line cowork wrote carries a banner the worker composed, in any \
        spelling — which is the half a folded rendering never fixed: the \
        characters were still there, one escape away from being read as a \
        boundary by anything less careful than `spokenByCowork`. \
        \(String(spokenByCowork(settled)))
        """)
        #expect(fact(Continuation.issued, in: settled) == Continuation.present, """
        and the fact a caller acts on survives: this dispatch left a handle \
        behind. `present` is not forgeable by a worker, because no worker \
        supplies it — it is cowork saying whether it is holding something, and \
        the bytes stay where `follow_up` reads them from. \(settled)
        """)
        #expect(fact("state", in: settled) == "succeeded", """
        Cowork's own identity and state are rendered above this channel, so they \
        survive it — which is exactly why the assertion above is the one that \
        matters here. The reach is narrower than the caller's task and it is not \
        nothing: everything below is the standing block and the transcript. \
        completion object and copied into its own control region. \(settled)
        """)
        #expect(canaryIsAbsent)
    }
}
//: @use-case:end dispatch.next_call.only_the_first_line_is_cowork_speaking
