import CoworkContract
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A host polls a task it does not recognise as ended forever. So every note,
/// one rebuilt after a restart included, reaches an ending, and once it has
/// one it never reads working again.
@Suite("daemon.tasks.a-rebuilt-note-always-reaches-an-ending", .timeLimit(.minutes(1)))
struct ARebuiltNoteAlwaysReachesAnEndingTests {
  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-note-whose-dispatch-is-gone-reads-completed
  @Test func `a note whose dispatch is not on record reads completed`() async throws {
    let task = try #require(TaskID(Self.task))
    let notes = MemoryTaskNoteStore([TaskNote(
      task: task,
      dispatch: DaemonStage.id(7),
      watch: .wait,
      session: "s_gone",
      createdAt: Date(timeIntervalSince1970: 0),
    )])
    let stage = try DaemonStage(taskNotes: notes)
    let (running, session) = try await Self.serving(stage)

    let read = try #require(try await Self.note(Self.asking(
      .readTask(request: "r1", task: Self.task),
      on: session,
    )))
    await stage.stop(running)

    #expect(read.progress == .completed(.noSuchDispatch(DaemonStage.id(7))))
    #expect(await notes.read(task)?.progress == read.progress, "the ending is written down")
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-note-whose-dispatch-is-gone-reads-completed

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-running-worker-reads-working-and-an-ended-one-never-again
  @Test func `a running worker reads working, and once it ended never reads working again`(
  ) async throws {
    let stage = try DaemonStage()
    let (running, session) = try await Self.serving(stage)
    _ = try await Self.asking(
      .noteTask(request: "n1", task: Self.task, dispatch: DaemonStage.id(1), watch: .launch),
      on: session,
    )

    let before = try await Self.asking(.readTask(request: "r1", task: Self.task), on: session)
    await stage.finish(0)
    await stage.records.completed(DaemonStage.id(1))
    try #require(await stage.records.read(DaemonStage.id(1))?.completion != nil)
    let after = try await Self.asking(.readTask(request: "r2", task: Self.task), on: session)
    await stage.stop(running)

    #expect(Self.note(before)?.progress == .working)
    guard case .completed(.ended) = Self.note(after)?.progress else {
      Issue.record("an ended worker's task reads completed")
      return
    }
    let kept = try await stage.taskNotes.read(#require(TaskID(Self.task)))
    #expect(kept?.progress == Self.note(after)?.progress, "kept, so it cannot go back")
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-running-worker-reads-working-and-an-ended-one-never-again

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.an-ending-is-written-once
  @Test func `an ending is written once`() async throws {
    let stage = try DaemonStage()
    let (running, session) = try await Self.serving(stage)
    _ = try await Self.asking(
      .noteTask(request: "n1", task: Self.task, dispatch: DaemonStage.id(1), watch: .launch),
      on: session,
    )

    let cancelled = try await Self.asking(
      .endTask(request: "e1", task: Self.task, progress: .cancelled),
      on: session,
    )
    let again = try await Self.asking(
      .endTask(request: "e2", task: Self.task, progress: .cancelled),
      on: session,
    )
    let otherwise = try await Self.asking(
      .endTask(
        request: "e3",
        task: Self.task,
        progress: .completed(.noSuchDispatch(DaemonStage.id(1))),
      ),
      on: session,
    )
    let working = try await Self.asking(
      .endTask(request: "e4", task: Self.task, progress: .working),
      on: session,
    )
    let read = try await Self.asking(.readTask(request: "r1", task: Self.task), on: session)
    await stage.stop(running)

    #expect(Self.note(cancelled)?.progress == .cancelled)
    #expect(Self.note(again)?.progress == .cancelled, "the same ending again is no change")
    #expect(Self.refusal(otherwise) == "task.already_ended")
    #expect(Self.refusal(working) == "task.not_an_ending")
    #expect(Self.note(read)?.progress == .cancelled, "though its worker still runs")
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.an-ending-is-written-once

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.an-unknown-task-is-refused-by-name
  @Test func `an unknown task is refused by name`() async throws {
    let stage = try DaemonStage()
    let (running, session) = try await Self.serving(stage)

    let read = try await Self.asking(.readTask(request: "r1", task: Self.task), on: session)
    let ended = try await Self.asking(
      .endTask(request: "e1", task: Self.task, progress: .cancelled),
      on: session,
    )
    await stage.stop(running)

    #expect(Self.refusal(read) == "task.unknown")
    #expect(Self.refusal(ended) == "task.unknown")
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.an-unknown-task-is-refused-by-name
  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-watch-ends-on-a-turn-finished-after-it-began
  @Test func `a watch ends on a turn finished after it began, and not on one from before`(
  ) async throws {
    let memory = MemoryRecordStore()
    let keeper = Self.keeper(memory)
    let id = DaemonStage.id(1)
    try await memory.create(Self.record(id))
    _ = try await memory.converse(id, .begin)
    _ = try await memory.converse(id, .awaitTurn(1))

    let waited = await Self.noted(Self.task, on: id, as: .wait, through: keeper)
    let replied = await Self.noted(Self.other, on: id, as: .reply, through: keeper)
    _ = try await memory.converse(id, .reply(expected: 1, text: "go on"))
    let running = await Self.progress(Self.other, through: keeper)
    _ = try await memory.converse(id, .awaitTurn(2))
    let finished = await Self.progress(Self.other, through: keeper)

    #expect(waited == .completed(.awaitingInput(turn: 1)), "a wait answers what is already there")
    #expect(replied == .working, "the turn being replied to is not the one it waits for")
    #expect(running == .working)
    #expect(finished == .completed(.awaitingInput(turn: 2)))
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-watch-ends-on-a-turn-finished-after-it-began

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-watch-ends-on-a-question-asked-after-it-began
  @Test func `a watch ends on a question asked after it began, and not on one from before`(
  ) async throws {
    let memory = MemoryRecordStore()
    let questions = MockStatedQuestions()
    let keeper = Self.keeper(memory, questions: questions)
    let id = DaemonStage.id(2)
    try await memory.create(Self.record(id))
    await questions.ask(Question(number: 1, text: "which one?"), of: id)

    let waited = await Self.noted(Self.task, on: id, as: .wait, through: keeper)
    let replied = await Self.noted(Self.other, on: id, as: .reply, through: keeper)
    await questions.ask(Question(number: 2, text: "and then?"), of: id)
    let asked = await Self.progress(Self.other, through: keeper)

    #expect(waited == .completed(.askedItsCaller(number: 1, text: "which one?")))
    #expect(replied == .working, "the question being answered is not the one it waits for")
    #expect(asked == .completed(.askedItsCaller(number: 2, text: "and then?")))
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-watch-ends-on-a-question-asked-after-it-began

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-reply-noted-after-delivery-waits-for-what-comes-next
  @Test func `a reply noted after it was delivered waits for what comes next`() async throws {
    let memory = MemoryRecordStore()
    let questions = MockStatedQuestions()
    let keeper = Self.keeper(memory, questions: questions)
    let turned = DaemonStage.id(5)
    let asked = DaemonStage.id(6)
    for id in [turned, asked] {
      try await memory.create(Self.record(id))
    }
    _ = try await memory.converse(turned, .begin)
    _ = try await memory.converse(turned, .awaitTurn(1))
    await questions.ask(Question(number: 1, text: "which one?"), of: asked)

    _ = try await memory.converse(turned, .reply(expected: 1, text: "go on"))
    await questions.answered(asked)
    let replied = await Self.noted(Self.task, on: turned, as: .reply, through: keeper)
    let answered = await Self.noted(Self.other, on: asked, as: .reply, through: keeper)
    _ = try await memory.converse(turned, .awaitTurn(2))
    await questions.ask(Question(number: 2, text: "and then?"), of: asked)
    let nextTurn = await Self.progress(Self.task, through: keeper)
    let nextQuestion = await Self.progress(Self.other, through: keeper)

    #expect(replied == .working, "the turn replied to is not the one it waits for")
    #expect(answered == .working, "the question answered is not the one it waits for")
    #expect(nextTurn == .completed(.awaitingInput(turn: 2)))
    #expect(nextQuestion == .completed(.askedItsCaller(number: 2, text: "and then?")))
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-reply-noted-after-delivery-waits-for-what-comes-next

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.a-start-named-by-the-asker-stands
  @Test func `a watch whose asker names its start ends on what landed before the note`(
  ) async throws {
    let memory = MemoryRecordStore()
    let questions = MockStatedQuestions()
    let keeper = Self.keeper(memory, questions: questions)
    let turned = DaemonStage.id(5)
    let asked = DaemonStage.id(6)
    for id in [turned, asked] {
      try await memory.create(Self.record(id))
    }
    _ = try await memory.converse(turned, .begin)
    _ = try await memory.converse(turned, .awaitTurn(1))
    await questions.ask(Question(number: 1, text: "which one?"), of: asked)

    _ = try await memory.converse(turned, .reply(expected: 1, text: "go on"))
    await questions.answered(asked)
    _ = try await memory.converse(turned, .awaitTurn(2))
    await questions.ask(Question(number: 2, text: "and then?"), of: asked)
    let nextTurn = await Self.noted(
      Self.task,
      on: turned,
      from: WatchStart(turn: 1),
      through: keeper,
    )
    let nextQuestion = await Self.noted(
      Self.other,
      on: asked,
      from: WatchStart(question: 1),
      through: keeper,
    )

    #expect(nextTurn == .completed(.awaitingInput(turn: 2)))
    #expect(nextQuestion == .completed(.askedItsCaller(number: 2, text: "and then?")))
  }

  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#unit-tests.a-start-named-by-the-asker-stands

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-settlement-fault-ends-the-watch
  @Test func `a settlement fault ends the watch, and an ending still settling does not`(
  ) async throws {
    let memory = MemoryRecordStore()
    let keeper = Self.keeper(memory)
    let id = DaemonStage.id(3)
    try await memory.create(Self.record(id))
    _ = await Self.noted(Self.task, on: id, as: .launch, through: keeper)

    try await memory.end(id, with: Ending(state: .cancelled, at: Date(timeIntervalSince1970: 1)))
    let settling = await Self.progress(Self.task, through: keeper)
    try await memory.fault(id, because: "the output could not be sealed")
    let faulted = await Self.progress(Self.task, through: keeper)

    #expect(settling == .working, "an ending is told once its settlement is discharged")
    #expect(faulted == .completed(.settlementFault(SaidFailure(
      word: .fault("settlement.faulted"),
      id: id.value,
    ))))
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-settlement-fault-ends-the-watch

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-record-that-cannot-be-read-ends-the-watch
  @Test func `a record that cannot be read ends the watch`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let keeper = TaskNoteKeeper(
      notes: MemoryTaskNoteStore(),
      records: records,
      questions: MockStatedQuestions(),
      wall: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    let id = DaemonStage.id(4)
    try await records.create(Self.record(id))
    _ = await Self.noted(Self.task, on: id, as: .launch, through: keeper)

    try Data("not a record".utf8).write(
      to: root.url.appending(path: "dispatches/\(id.value)/record.json"),
    )
    let read = await Self.progress(Self.task, through: keeper)

    guard case .completed(.recordUnreadable) = read else {
      Issue.record("an unreadable record ends the watch: \(String(describing: read))")
      return
    }
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.a-record-that-cannot-be-read-ends-the-watch

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.two-endings-at-once-leave-exactly-one
  @Test func `two endings at once leave exactly one`() async throws {
    let root = try TemporaryRoot()
    let notes = FileTaskNoteStore(root: root.url)

    var winners: [Int] = []
    for round in 0 ..< 40 {
      let task = try #require(TaskID(Self.task + "\(round)"))
      _ = try await notes.note(TaskNote(
        task: task,
        dispatch: DaemonStage.id(1),
        watch: .launch,
        session: "s_one",
        createdAt: Date(timeIntervalSince1970: 0),
      ))
      let endings: [TaskProgress] = [.cancelled, .completed(.noSuchDispatch(DaemonStage.id(1)))]
      let won = await withTaskGroup(of: Int.self) { group in
        for ending in endings {
          group.addTask {
            await (try? notes.settle(task, as: ending)) == nil ? 0 : 1
          }
        }
        return await group.reduce(0, +)
      }
      winners.append(won)
    }

    #expect(
      winners.allSatisfy { $0 == 1 },
      "each round, one ending stood and the other was refused",
    )
  }
  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.two-endings-at-once-leave-exactly-one
}

// Many watches on one ending, and an ending against a question: tests of the
// suite, kept in an extension so the suite body stays within its length.
extension ARebuiltNoteAlwaysReachesAnEndingTests {
  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.every-watch-on-one-dispatch-reads-its-one-ending
  @Test func `every watch on one dispatch reads its one ending, and one on another reads working`(
  ) async throws {
    let memory = MemoryRecordStore()
    let keeper = Self.keeper(memory)
    let ended = DaemonStage.id(1)
    let other = DaemonStage.id(2)
    try await memory.create(Self.record(ended))
    try await memory.create(Self.record(other))
    let watches = (1 ... 3).map { Self.task + "\($0)" }
    for task in watches {
      _ = await Self.noted(task, on: ended, as: .launch, through: keeper)
    }
    _ = await Self.noted(Self.other, on: other, as: .launch, through: keeper)

    let ending = Ending(state: .succeeded, at: Date(timeIntervalSince1970: 1))
    try await memory.end(ended, with: ending)
    try await memory.complete(
      ended,
      with: Completion(at: Date(timeIntervalSince1970: 2), processObserved: true),
    )
    var rounds: [[TaskProgress?]] = []
    for _ in 1 ... 2 {
      var round: [TaskProgress?] = []
      for task in watches + [Self.other] {
        await round.append(Self.progress(task, through: keeper))
      }
      rounds.append(round)
    }

    #expect(rounds[0] == Array(repeating: .completed(.ended(ending)), count: 3) + [.working])
    #expect(rounds[1] == rounds[0], "each ending is written once and none reads working again")
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.every-watch-on-one-dispatch-reads-its-one-ending

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.an-ending-beats-a-question
  @Test func `an ending beats a question, and a question writes nothing to the record`(
  ) async throws {
    let memory = MemoryRecordStore()
    let questions = MockStatedQuestions()
    let keeper = Self.keeper(memory, questions: questions)
    let late = Question(number: 1, text: "too late")
    let ending = Ending(state: .succeeded, at: Date(timeIntervalSince1970: 1))

    let settled = DaemonStage.id(5)
    try await memory.create(Self.record(settled))
    _ = await Self.noted(Self.task + "1", on: settled, as: .launch, through: keeper)
    await questions.ask(late, of: settled)
    try await memory.end(settled, with: ending)
    try await memory.complete(
      settled,
      with: Completion(at: Date(timeIntervalSince1970: 2), processObserved: true),
    )
    #expect(await Self.progress(Self.task + "1", through: keeper) == .completed(.ended(ending)))

    let settling = DaemonStage.id(6)
    try await memory.create(Self.record(settling))
    _ = await Self.noted(Self.task + "2", on: settling, as: .launch, through: keeper)
    await questions.ask(late, of: settling)
    try await memory.end(settling, with: ending)
    // r76: the keeper reads the question before it asks whether an ending is
    // still settling, so this reads asked where the use case says working.
    await withKnownIssue("r76: a question ends a task whose ending is still settling") {
      #expect(
        await Self.progress(Self.task + "2", through: keeper) == .working,
        "an ending still settling reads working, question or not",
      )
    }

    let asking = DaemonStage.id(7)
    try await memory.create(Self.record(asking))
    _ = await Self.noted(Self.task + "3", on: asking, as: .launch, through: keeper)
    await questions.ask(late, of: asking)
    #expect(await Self.progress(Self.task + "3", through: keeper) ==
      .completed(.askedItsCaller(number: 1, text: "too late")))
    #expect(await memory.read(asking)?.ending == nil, "a question writes nothing")
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#unit-tests.an-ending-beats-a-question
}

private extension ARebuiltNoteAlwaysReachesAnEndingTests {
  static let other = "YW5vdGhlci1ob3N0LXRhc2s"

  static func keeper(
    _ records: MemoryRecordStore,
    questions: MockStatedQuestions = MockStatedQuestions(),
  ) -> TaskNoteKeeper {
    TaskNoteKeeper(
      notes: MemoryTaskNoteStore(),
      records: records,
      questions: questions,
      wall: ManualClock(),
      failures: MemoryFailureReporter(),
    )
  }

  static func record(_ id: DispatchID) -> Record {
    Record(
      id: id,
      backend: "c",
      intent: "watched",
      origin: Origin(session: "s_one"),
      startedAt: Date(timeIntervalSince1970: 0),
    )
  }

  /// Notes a task, then reads it once: where it stands as soon as it began.
  static func noted(
    _ task: String,
    on id: DispatchID,
    as watch: TaskWatch,
    through keeper: TaskNoteKeeper,
  ) async -> TaskProgress? {
    _ = await keeper.answer(
      .noteTask(request: "n", task: task, dispatch: id, watch: watch),
      for: "s_one",
    )
    return await progress(task, through: keeper)
  }

  /// Notes a reply watch from the start its asker named, then reads it.
  static func noted(
    _ task: String,
    on id: DispatchID,
    from start: WatchStart,
    through keeper: TaskNoteKeeper,
  ) async -> TaskProgress? {
    _ = await keeper.answer(
      .noteTask(request: "n", task: task, dispatch: id, watch: .reply, start: start),
      for: "s_one",
    )
    return await progress(task, through: keeper)
  }

  static func progress(_ task: String, through keeper: TaskNoteKeeper) async -> TaskProgress? {
    await note(keeper.answer(.readTask(request: "r", task: task), for: "s_one"))?.progress
  }

  static let task = "Zm9yLXRoZS1ob3N0LXRhc2s"

  /// Asks once on an attached session and answers what came back.
  static func asking(_ ask: SessionAsk, on session: MemorySession) async throws -> RegistryResult {
    let request = try #require(RegistryInput.request(ask))
    await session.ask(ask)
    return try #require(await session.answer(for: request)).result
  }

  static func note(_ result: RegistryResult) -> TaskNote? {
    guard case let .taskNote(note) = result else { return nil }
    return note
  }

  static func refusal(_ result: RegistryResult) -> String? {
    guard case let .failed(said) = result else { return nil }
    return said.word.text
  }

  /// A daemon serving one attached session that has started one worker.
  static func serving(
    _ stage: DaemonStage,
  ) async throws -> (Task<Departure, Never>, MemorySession) {
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawner.until { $0.handles.count == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    return (running, session)
  }
}
