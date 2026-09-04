//: @use-case:worker.answer.a_parent_waiting_on_a_dispatch_is_released_by_its_childs_question
@testable import CoworkKit
import Foundation
import Testing

/// THE DEADLOCK, AND THE TWO HALVES OF KILLING IT.
///
/// A worker that calls `ask_parent` stops until somebody answers. A parent that
/// calls `dispatch_wait` sleeps until the dispatch is FINISHED — the ending and
/// its evidence, which is `isTerminal && settlement != .pending`. A question is
/// neither, so on the shipped rule the parent sleeps straight through it: child
/// waits for parent, parent waits for child, and the only thing that ends it is
/// the wait's own ceiling running out on work that was never going to move.
///
/// `wait` gains a FOURTH clause, beside the three the live-session design
/// already gave it:
///
/// ```
///   already terminal        → return AT ONCE. nothing will ever change.
///   reaches awaiting_input  → return. it is the caller's turn.
///   ALREADY awaiting_input  → WAIT. the caller holds the turn and is asking
///                             what happens NEXT.
///   a question outstanding  → return AT ONCE, whether it arrived during this
///                             call or before it.
/// ```
///
/// **The fourth is deliberately not shaped like the third**, and the difference
/// is the whole reason it is safe. A caller reaches `awaiting_input` by its own
/// act — it replied, or a previous wait told it — so a wait beginning there is
/// asking a new question and is made to wait. A caller did NOTHING to cause its
/// worker to ask, so a wait beginning on an outstanding question has learned
/// nothing yet, and making it wait is the deadlock with an extra step. The
/// reply it gets back carries the question, its number, and how to answer it.
@Suite
struct AParentDoesNotSleepThroughItsChildsQuestionTests {
    private let root: URL

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("child-question-\(UUID().uuidString)")
    }

    /// A registry holding one dispatch whose worker is registered and running,
    /// so a wait on it genuinely has to wait.
    private func running(_ id: DispatchID) async throws -> Registry {
        let registry = Registry(records: try FileSystemDispatchRecords(root: root),
                                owner: Epoch(value: "epoch-question"),
                                outputRoot: root)
        try await registry.admit(DispatchRecord(id: id, backend: "b", task: "t", workspace: nil))
        guard case let .proceed(token, _) = await registry.authorizeLaunch(id),
              case .continue = await registry.registerSpawn(id, token: token) else {
            Issue.record("the fixture could not put a dispatch in flight")
            return registry
        }
        return registry
    }

    /// The worker's own half: it writes a question into the journal cowork gave
    /// it. Nothing here pretends to be the child SERVER — what is being pinned
    /// is what cowork does about a question, not how the child produced one.
    @discardableResult
    private func workerAsks(_ text: String, of id: DispatchID) throws -> WorkerQuestion {
        let journal = WorkerJournal.of(id, under: root)
        try journal.make()
        return try journal.ask(text)
    }

    // MARK: A wait that begins on a question already asked

    @Test func `a wait beginning on an outstanding question returns at once`() async throws {
        let id = DispatchID(value: "d_ASKED-FIRST")
        let registry = try await running(id)
        try workerAsks("staging or live?", of: id)

        let started = ContinuousClock.now
        // TWO MINUTES, so the gap between the two behaviours is unmistakable
        // rather than a matter of scheduling. The shipped rule returns at 120s
        // with the dispatch exactly as it was; this one returns immediately.
        let held = await registry.held(id, for: .seconds(120))
        let elapsed = ContinuousClock.now - started

        #expect(elapsed < .seconds(5), """
        The child asked before the parent looked, which is the ordinary race and \
        the one the release-on-arrival half cannot catch. Took \(elapsed).
        """)
        // NOTHING IS INVENTED. The dispatch has not ended and the wait says so:
        // the state is still `running`, because a worker holding its context and
        // waiting for an answer has not finished anything.
        #expect(held.record?.state == .running)
        // And it was not the ceiling that released it, which is the fact a
        // caller reads to tell "your worker wants you" from "still going".
        #expect(held.expiry == nil)
    }

    @Test func `a wait already running returns when the question arrives`() async throws {
        let id = DispatchID(value: "d_ASKED-DURING")
        let registry = try await running(id)
        await registry.beginWatchingForQuestions(of: id)

        let started = ContinuousClock.now
        let waiting = Task { await registry.held(id, for: .seconds(120)) }
        try await Task.sleep(for: .milliseconds(200))
        try workerAsks("which branch?", of: id)
        let held = await waiting.value
        let elapsed = ContinuousClock.now - started

        // WHAT RELEASED IT, not how fast. An elapsed-time assertion here is a
        // measurement of the machine — this suite runs beside three hundred
        // others and a 100ms watcher beat can be starved for seconds — and the
        // property being pinned is not speed. `expiry` is `nil` only when
        // something OTHER than this call's own ceiling gave the waiter back, and
        // the only other thing that can is the question arriving.
        #expect(held.expiry == nil,
                "released by the question, not by the ceiling, after \(elapsed)")
        #expect(elapsed < .seconds(120), "and comfortably inside the limit: \(elapsed)")
        #expect(held.record?.state == .running)
    }

    @Test func `a worker that is getting on with it is still waited for`() async throws {
        // THE CONTRACT THAT MUST NOT WEAKEN. A wait returns early because a
        // worker wants something, never because a worker exists — a build that
        // returned on every poll would turn `dispatch_wait` into `dispatch_status`
        // with a longer name and spin every orchestrator on the machine.
        let id = DispatchID(value: "d_NO-QUESTION")
        let registry = try await running(id)
        await registry.beginWatchingForQuestions(of: id)

        let started = ContinuousClock.now
        let held = await registry.held(id, for: .seconds(1))
        let elapsed = ContinuousClock.now - started

        #expect(elapsed >= .milliseconds(900), "it waited out its own limit: \(elapsed)")
        #expect(held.expiry != nil, "and it says the ceiling is what released it")
    }

    @Test func `a watcher that loses a read to the store keeps watching`() async throws {
        // THE RACE THAT PUTS THE DEADLOCK BACK. A record is renamed into place,
        // so a reader can lose one — `superviseSession` tolerates forty
        // consecutive misses and says exactly that. A watcher that exited on
        // the first would be gone before the question it exists to notice: lose
        // a read at second 1, and a wait registered at second 5 sleeps through
        // a question asked at second 60 with nothing left to release it.
        let id = DispatchID(value: "d_UNREADABLE-ONCE")
        let registry = try await running(id)
        await registry.beginWatchingForQuestions(of: id)

        // Unreadable for several beats, then readable again. The watcher must
        // still be there on the other side of it.
        let record = root.appendingPathComponent(id.value).appendingPathComponent("record.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000],
                                              ofItemAtPath: record.path)
        try await Task.sleep(for: .milliseconds(600))
        try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                              ofItemAtPath: record.path)

        let waiting = Task { await registry.held(id, for: .seconds(60)) }
        try await Task.sleep(for: .milliseconds(300))
        try workerAsks("still there?", of: id)
        let held = await waiting.value

        #expect(held.expiry == nil, """
        Released by the question. A watcher that gave up on the store's ordinary \
        noise leaves this wait to its own ceiling, which is the deadlock wearing \
        a different cause.
        """)
    }

    // MARK: Answering it

    @Test func `an answer reaches the worker where the worker is watching`() async throws {
        let id = DispatchID(value: "d_ANSWERED")
        let registry = try await running(id)
        let asked = try workerAsks("staging or live?", of: id)

        let answered = await registry.answerWorkerQuestion(id, answering: asked.number,
                                                           with: "live, and take a backup first")

        guard case .success = answered else {
            Issue.record("a live question was not answerable: \(answered)")
            return
        }
        // The worker reads its own directory and finds the answer under the
        // number it was given.
        let journal = WorkerJournal.of(id, under: root)
        #expect(journal.answer(to: asked.number)?.text == "live, and take a backup first")
        // And nothing is outstanding any more, so the parent is not asked twice
        // and `wait` goes back to waiting.
        #expect(journal.pending == nil)
    }

    @Test func `an answer naming a question that is not the one outstanding is refused`()
        async throws
    {
        let id = DispatchID(value: "d_WRONG-NUMBER")
        let registry = try await running(id)
        try workerAsks("staging or live?", of: id)

        // No absent, zero, wildcard or latest question. A delayed answer that
        // named the wrong one would release a worker with the answer to
        // something else, and the worker would carry on with it.
        let answered = await registry.answerWorkerQuestion(id, answering: 7, with: "live")

        guard case let .failure(refusal) = answered else {
            Issue.record("an answer to a question nobody asked was admitted")
            return
        }
        #expect(refusal == .noSuchQuestion(named: 7, outstanding: 1))
        #expect(WorkerJournal.of(id, under: root).answers().isEmpty,
                "refused means not written: a worker must not find half an answer")
    }

    @Test func `an answer to a worker that asked nothing is refused by name`() async throws {
        let id = DispatchID(value: "d_NOT-ASKING")
        let registry = try await running(id)

        let answered = await registry.answerWorkerQuestion(id, answering: 1, with: "live")

        guard case let .failure(refusal) = answered else {
            Issue.record("a worker that asked nothing was answered anyway")
            return
        }
        #expect(refusal == .notAsking(id))
    }

    // MARK: What a parent is told when its answer is too long

    @Test func `an oversized answer is refused in the bound actually in force`() async throws {
        // MEASURED against the shipped binary: a 2 MiB answer was refused as
        // `message.too_long: … a message may be 4096 at most`, and five thousand
        // bytes were accepted in the same run. Wrong by 256 times, and named as
        // the CHILD's `tell_parent` refusal at the PARENT's `dispatch_reply`
        // door — so the one number a caller would act on was the one number that
        // was not true.
        let id = DispatchID(value: "d_OVERSIZED-ANSWER")
        let registry = try await running(id)
        try workerAsks("how big may an answer be?", of: id)

        let over = String(repeating: "y", count: SessionBound.messageBytes + 1)
        let answered = await registry.answerWorkerQuestion(id, answering: 1, with: over)

        guard case let .failure(refusal) = answered else {
            Issue.record("an answer past the bound was admitted")
            return
        }
        #expect(refusal == .tooLong(bytes: SessionBound.messageBytes + 1,
                                    limit: SessionBound.messageBytes))
        #expect(refusal.message.contains("\(SessionBound.messageBytes)"),
                "the bound a caller is told is the bound it will be measured against")
        #expect(!refusal.message.contains("4096"), """
        the field bound belongs to a worker's own message; an answer is a caller's words \
        and carries the bound a caller's message to a worker already has
        """)
        #expect(!refusal.message.contains("message.too_long"),
                "and it is not the child's refusal wearing the parent's door")
        #expect(WorkerJournal.of(id, under: root).answers().isEmpty,
                "refused means not written")
    }

    @Test func `an answer well past the field bound and under the real one lands`() async throws {
        // The other side of the same measurement: five thousand bytes is over
        // the 4,096 the old refusal named and comfortably under the 1 MiB in
        // force, and it has always been accepted. A refusal naming 4,096 was
        // therefore contradicted by the very next call.
        let id = DispatchID(value: "d_LONG-BUT-FINE")
        let registry = try await running(id)
        try workerAsks("how big may an answer be?", of: id)

        let long = String(repeating: "x", count: 5000)
        let answered = await registry.answerWorkerQuestion(id, answering: 1, with: long)

        guard case .success = answered else {
            Issue.record("an answer inside the bound was refused: \(answered)")
            return
        }
        #expect(WorkerJournal.of(id, under: root).answer(to: 1)?.text == long)
    }

    @Test func `an answer to a dispatch that has ended is refused rather than written`()
        async throws
    {
        // The journal outlives the run, so a question is still in it after the
        // worker has gone. Writing an answer there would be cowork accepting a
        // reply for a process that exited, and telling its caller it landed.
        let id = DispatchID(value: "d_ALREADY-OVER")
        let registry = try await running(id)
        try workerAsks("staging or live?", of: id)
        _ = await registry.cancel(id)

        let answered = await registry.answerWorkerQuestion(id, answering: 1, with: "live")

        guard case let .failure(refusal) = answered else {
            Issue.record("a dispatch that has ended took an answer")
            return
        }
        #expect(refusal == .workerHasGone(id, state: .cancelled))
        #expect(WorkerJournal.of(id, under: root).answers().isEmpty)
    }
}
//: @use-case:end worker.answer.a_parent_waiting_on_a_dispatch_is_released_by_its_childs_question
