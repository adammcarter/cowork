import CoworkContract
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import CoworkWorkers

/// Makes, reads and ends task notes for one session's asks.
///
/// A read reckons the task from its dispatch's record, and an ending it finds
/// is written down before it is answered: a host polls until a task says it
/// ended, so once one has, it never reads working again.
struct TaskNoteKeeper: FailureSaying {
  let notes: any TaskNoteStoring
  let records: any RecordStoring
  let questions: any QuestionWatching
  let wall: any WallClock
  let failures: any FailureReporting

  func answer(_ ask: SessionAsk, for session: String) async -> RegistryResult {
    switch ask {
    case let .noteTask(_, task, dispatch, watch, start):
      guard let task = TaskID(task) else { return await say(DaemonRefusal.taskMalformedID) }
      return await note(task, dispatch: dispatch, watch: watch, from: start, for: session)
    case let .readTask(_, task):
      guard let task = TaskID(task) else { return await say(DaemonRefusal.taskMalformedID) }
      return await read(task)
    case let .endTask(_, task, progress):
      guard let task = TaskID(task) else { return await say(DaemonRefusal.taskMalformedID) }
      return await outcome { () async throws(TaskNoteFailure) in
        try await notes.settle(task, as: progress)
      }
    default:
      return await say(DaemonRefusal.requestMalformed("not a task ask"))
    }
  }

  private func note(
    _ task: TaskID,
    dispatch: DispatchID,
    watch: TaskWatch,
    from anchored: WatchStart?,
    for session: String,
  ) async -> RegistryResult {
    let record: Record
    do {
      guard let found = try await records.read(dispatch) else {
        return await say(DaemonRefusal.taskNoSuchDispatch, about: task)
      }
      record = found
    } catch {
      return await say(DaemonRefusal.taskUnreadable(error.detail ?? error.word.text), about: task)
    }
    let start = if let anchored {
      anchored
    } else {
      await start(of: watch, on: record)
    }
    let note = await TaskNote(
      task: task,
      dispatch: dispatch,
      watch: watch,
      start: start,
      session: session,
      createdAt: wall.date,
    )
    return await outcome { () async throws(TaskNoteFailure) in
      try await notes.note(note)
    }
  }

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#where-a-watch-starts
  /// Where a watch starts when its asker named none. A launch or a wait
  /// answers whatever the dispatch already needs, as a wait does. A reply or a
  /// resume noted before its delivery passes over the question being answered
  /// and the turn being replied to, so it waits for what comes next.
  private func start(of watch: TaskWatch, on record: Record) async -> WatchStart {
    switch watch {
    case .launch, .wait:
      return WatchStart()
    case .reply, .resume:
      let asked = await questions.question(for: record.id)
      let awaiting = record.conversation.flatMap { $0.phase == .awaiting ? $0.turn : nil }
      return WatchStart(question: asked?.number ?? 0, turn: awaiting ?? 0)
    }
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#where-a-watch-starts

  private func read(_ task: TaskID) async -> RegistryResult {
    await outcome { () async throws(TaskNoteFailure) in
      guard let kept = try await notes.read(task) else { throw .unknown(task) }
      guard !kept.progress.isTerminal else { return kept }
      let reckoned = await reckon(kept)
      guard reckoned.isTerminal else { return kept }
      do throws(TaskNoteFailure) {
        return try await notes.settle(task, as: reckoned)
      } catch .alreadyEnded {
        // Somebody else ended it first; theirs stands.
        return try await notes.read(task) ?? kept
      }
    }
  }

  // @use-case:daemon.tasks.a-rebuilt-note-always-reaches-an-ending#reckoned-from-the-record
  /// Where the task stands by its dispatch's record: ended once the record is
  /// settled, or once something new since the watch began wants the host.
  private func reckon(_ note: TaskNote) async -> TaskProgress {
    let record: Record
    do {
      guard let found = try await records.read(note.dispatch) else {
        return .completed(.noSuchDispatch(note.dispatch))
      }
      record = found
    } catch {
      let unreadable = error.about(note.dispatch.value)
      await writeDown(unreadable)
      return .completed(.recordUnreadable(unreadable.said))
    }
    if record.completion != nil, let ending = record.ending {
      return .completed(.ended(ending))
    }
    // The stored fault is its word, or an old record's text: either way the
    // note says the settlement faulted, about this dispatch, and no more.
    if record.settlementFault != nil {
      return .completed(.settlementFault(SaidFailure(
        word: SettlementFault.persisted("").word,
        id: note.dispatch.value,
      )))
    }
    if record.ending == nil, let journal = record.conversation, journal.phase == .awaiting,
       journal.turn > note.start.turn
    {
      return .completed(.awaitingInput(turn: journal.turn))
    }
    // An ending still settling wins over a question: the task reads working
    // until the record completes, and then it reads the ending.
    if record.ending == nil, let question = await questions.question(for: note.dispatch),
       question.number > note.start.question
    {
      return .completed(.askedItsCaller(number: question.number, text: question.text))
    }
    return .working
  }

  // @use-case:end daemon.tasks.a-rebuilt-note-always-reaches-an-ending#reckoned-from-the-record

  private func outcome(
    _ body: () async throws(TaskNoteFailure) -> TaskNote,
  ) async -> RegistryResult {
    do {
      return try await .taskNote(body())
    } catch {
      return await say(error)
    }
  }
}
