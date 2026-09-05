//: @use-case:dispatch.continuation.a_follow_up_is_a_new_dispatch_and_never_an_amendment
import Foundation
import Testing

/// The journey for
/// `dispatch.continuation.a_follow_up_is_a_new_dispatch_and_never_an_amendment`.
///
/// A follow-up is its own dispatch with its own identifier, record, transcript
/// and ending. It does not amend, reopen or extend the earlier record — **that
/// record settled, and a settled record is not rewritten** (ADR 018).
///
/// ```
///   the predecessor            the follow-up
///   ──────────────            ─────────────
///   its own id                a DIFFERENT id, minted by cowork
///   its own transcript        its own, and never appended to the first
///   its own ending            its own, decided by its own worker
///   settled, byte for byte    ← nothing here touches anything there
/// ```
///
/// The last line is the one worth proving with a real store rather than an
/// assertion about intent: the predecessor's rendering is captured before the
/// follow-up and compared after it, and its `record.json` bytes with it. A
/// build that reopened the record to hang lineage off it would leave both
/// changed, and neither would show up in a test that only read the new
/// dispatch.
@Suite
struct AFollowUpIsANewDispatchNotAnAmendmentJourney {
    private let stage: JourneyStage

    init() throws {
        stage = try JourneyStage()
    }

    private let subject = "a follow-up is a new dispatch"
    private var handle: String { "N-CARRIED-FORWARD" }
    private var recordsRoot: String { stage.path("dispatches") }

    private func world() throws -> [String: String] {
        try stage.configured(stage.continuingBackend(
            "agent",
            running: try stage.continuationExecutable(
                "newdispatch",
                ContinuationWorkers.echoing(handle, saying: followUpPayload(subject)))))
    }

    private func recordBytes(of id: String) -> Data? {
        FileManager.default.contents(
            atPath: (recordsRoot as NSString).appendingPathComponent("\(id)/record.json"))
    }

    @Test func `mints its own identifier rather than handing the predecessors back`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), first"),
                                             backend: "agent", in: environment)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), second"),
                                  in: environment)

        #expect(!next.reply.isError, "the follow-up was admitted: \(next.reply.text)")
        #expect(identifier(next.reply) != first.id,
                """
                its own identifier. A tool that answered with the predecessor's would have \
                extended a settled dispatch rather than started one: \(next.reply.text)
                """)
        #expect(fact("id", in: next.status) == identifier(next.reply),
                "and the record it names is the one it answered with: \(next.status)")
        #expect(try dispatchIDsListed(in: environment).count == 2,
                "two dispatches in the root, not one that grew")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `leaves the predecessors settled record exactly as it found it`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), settled"),
                                             backend: "agent", in: environment)
        let before = try statusOf(first.id, in: environment)
        let bytesBefore = recordBytes(of: first.id)

        let next = try followedUp(first.id, task: followUpPayload("\(subject), after"),
                                  in: environment)
        #expect(!next.reply.isError,
                """
                a follow-up really did happen, or "the record is unchanged" is a claim about \
                a call that never took place: \(next.reply.text)
                """)

        #expect(try statusOf(first.id, in: environment) == before,
                """
                a settled record is not rewritten (ADR 018). Not its state, not its verdict, \
                and not a lineage field hung off it afterwards
                """)
        #expect(recordBytes(of: first.id) == bytesBefore,
                """
                and the bytes on disk are the same bytes — read from the store rather than \
                from a rendering, because a build could rewrite a record and render it the \
                same way
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `keeps its own transcript rather than appending to the predecessors`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try world()
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), turn one"),
                                             backend: "agent", in: environment)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), turn two"),
                                  in: environment)

        #expect(spokenOnStdout(next.status).contains("resumed"),
                """
                the follow-up's transcript is its OWN worker's output — the resumed branch, \
                which only a run that was handed a handle can produce: \(next.status)
                """)
        #expect(!spokenOnStdout(next.status).contains("fresh"),
                """
                and it does not carry the predecessor's words as well. Two runs, two \
                transcripts: joining them would invent a conversation nobody can page \
                through: \(next.status)
                """)
        // THE CALL CHANGED, AND THE CLAIM DID NOT — and this is the one of the
        // three where that mattered, because nothing else in this repository
        // proves it.
        //
        // It read `fact("task", …)` off the reply `followedUp` already had,
        // because until `7d0ec2d` cowork stated a bare `task:` on every reply. That
        // key is REMOVED, not renamed and not aliased: what a default reply now
        // carries is a bounded, escaped HEAD, and a head is not the caller's
        // bytes. Comparing a head against the payload would pass here only
        // because this payload happens to be 57 ASCII characters — it would stop
        // proving anything the moment somebody lengthened the fixture, which is
        // the quietest way for a claim to stop being tested.
        //
        // So the exact bytes are asked for by name, in a second read. The claim
        // is the one it always was, proved on the same evidence it always used:
        // the follow-up's own record holds the task its CALLER gave, and never
        // the predecessor's. Byte-for-byte now, where `fact` compared one line.
        //
        // (`standing` is named in the prose below and asserted on its own at
        // `inherits the backend and the workspace and nothing else`; nothing
        // here is carrying that claim.)
        let exact = try statusOf(identifier(next.reply), in: environment,
                                 detail: "with_full_task")
        #expect(exactTask(in: exact) == followUpPayload("\(subject), turn two"),
                """
                the task is the caller's NEW one, never inherited — and `standing` prose is \
                not inherited either, because rules that silently survived a dispatch \
                boundary are rules nobody chose: \(exact)
                """)
        #expect(exactTask(in: exact) != followUpPayload("\(subject), turn one"),
                """
                and it is specifically not the PREDECESSOR'S. Asserted on its own because \
                equality above could be satisfied by a build that got the right answer for \
                the wrong reason, and inheritance is the failure this row exists to catch: \
                \(exact)
                """)
        // The DEFAULT reply — the one a caller reads without asking for anything
        // — must not show the predecessor's task either. The exact-bytes read
        // above proves what the record HOLDS; this proves what a caller is
        // SHOWN, and a build that bounded the head off the wrong string would
        // pass the first and fail this.
        let head = try #require(fact("task-display", in: next.status),
                                "the follow-up's reply states no bounded head: \(next.status)")
        #expect(head.contains("turn two"),
                "the head a caller reads is not the follow-up's own task: \(next.status)")
        #expect(!head.contains("turn one"),
                "the head a caller reads carries the PREDECESSOR'S task: \(next.status)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `inherits the backend and the workspace and nothing else`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let environment = try stage.configured(stage.continuingBackend(
            "agent",
            running: try stage.continuationExecutable(
                "inheriting",
                ContinuationWorkers.echoing(handle, saying: followUpPayload(subject))),
            workspaceArgs: ["--cwd", "{workspace}"]))
        let place = stage.path("inherited-workspace")
        try FileManager.default.createDirectory(atPath: place, withIntermediateDirectories: true)

        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), placed"),
                                             backend: "agent", workspace: place, in: environment)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), still placed"),
                                  in: environment)

        #expect(fact("backend", in: next.status) == "agent",
                "the backend comes from the predecessor, not from a caller's argument: \(next.status)")
        #expect(fact("workspace", in: next.status) == place,
                """
                and so does the workspace — a continuation into a different directory is a \
                different piece of work wearing the same handle: \(next.status)
                """)
        #expect(!coworkStates("standing.requested", in: next.status),
                "standing prose is the caller's to supply again, or to omit: \(next.status)")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `sends the handle back after the workspace flags rather than anywhere else`()
        throws {
        // The spec decides this ordering rather than leaving it to whoever
        // wrote the launch, because it is observable to a real agent — and
        // every other journey's worker deliberately SCANS for the handle, so
        // not one of them could tell a correct order from a wrong one. Station
        // 8 found the decision unpinned; this reads the argv the worker was
        // actually handed.
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        let argv = stage.path("ordered-argv")
        let environment = try stage.configured(stage.continuingBackend(
            "agent",
            running: try stage.continuationExecutable(
                "ordering",
                ContinuationWorkers.recordingItsArgv(to: argv, issuing: handle,
                                                     saying: followUpPayload(subject))),
            arguments: ["run", "{task}"],
            workspaceArgs: ["--cwd", "{workspace}"]))
        let place = stage.path("ordered-workspace")
        try FileManager.default.createDirectory(atPath: place, withIntermediateDirectories: true)

        let task = followUpPayload("\(subject), placed")
        let first = try dispatchedAndSettled(task: task, backend: "agent", workspace: place,
                                             in: environment)
        // Only the follow-up's launch is the subject; the predecessor's argv
        // was written to the same file and would otherwise be read as part of it.
        try FileManager.default.removeItem(atPath: argv)
        let continuing = followUpPayload("\(subject), continuing")
        _ = try followedUp(first.id, task: continuing, in: environment)

        let handed = (try String(contentsOfFile: argv, encoding: .utf8))
            .split(separator: "\n", omittingEmptySubsequences: false)
            .dropLast().map(String.init)
        // `place` as the kernel spells it, since 2026-09-05: the worker is
        // handed the directory it is standing in, `/private/var/…`, not the
        // standardized spelling the journey minted it under.
        var real = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let standingIn = realpath(place, &real).map { String(cString: $0) } ?? place
        #expect(handed == ["run", continuing, "--cwd", standingIn, "--resume", handle],
                """
                the row's own arguments, then the workspace flags, then the resume flags — \
                and the handle immediately after the flag that introduces it, never a flag \
                with nothing behind it: \(handed)
                """)
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }

    @Test func `ends on its own account rather than borrowing the predecessors ending`() throws {
        #expect(canaryIsAbsent, "the canary was already there before this journey ran")
        // The predecessor succeeds; the follow-up's own run fails. A build that
        // carried the earlier ending forward — or that let the follow-up revise
        // it — would show one of these two answers twice.
        let environment = try stage.configured(stage.continuingBackend(
            "agent",
            running: try stage.continuationExecutable(
                "ownending",
                ContinuationWorkers.refusingTheHandle(
                    handle, saying: followUpPayload(subject)))))
        let first = try dispatchedAndSettled(task: followUpPayload("\(subject), succeeds"),
                                             backend: "agent", in: environment)
        let next = try followedUp(first.id, task: followUpPayload("\(subject), fails"),
                                  in: environment)

        #expect(fact("state", in: first.status) == "succeeded",
                "the predecessor's ending: \(first.status)")
        #expect(fact("state", in: next.status) == "failed",
                """
                and the follow-up's own, decided by its own worker. Two records, two endings, \
                neither able to change the other: \(next.status)
                """)
        #expect(fact("state", in: try statusOf(first.id, in: environment)) == "succeeded",
                "the predecessor's ending still stands after the follow-up failed")
        #expect(canaryIsAbsent, "a journey's worker created the canary path")
    }
}
//: @use-case:end dispatch.continuation.a_follow_up_is_a_new_dispatch_and_never_an_amendment
