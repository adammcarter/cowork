import CoworkRecords
import CoworkRegistry
import CoworkTransport

/// Makes, reads and ends task notes for one session's asks.
///
/// A read reckons the task from its dispatch's record, and an ending it finds
/// is written down before it is answered: a host polls until a task says it
/// ended, so once one has, it never reads working again.
struct TaskNoteKeeper {
  let notes: any TaskNoteStoring
  let records: any RecordStoring
  let questions: any QuestionWatching
  let wall: any WallClock

  func answer(_ ask: SessionAsk, for session: String) async -> RegistryResult {
    switch ask {
    case let .noteTask(_, task, dispatch, watch, start):
      guard let task = TaskID(task) else { return Self.refused("malformed_id") }
      return await note(task, dispatch: dispatch, watch: watch, from: start, for: session)
    case let .readTask(_, task):
      guard let task = TaskID(task) else { return Self.refused("malformed_id") }
      return await read(task)
    case let .endTask(_, task, progress):
      guard let task = TaskID(task) else { return Self.refused("malformed_id") }
      return await outcome { () async throws(TaskNoteFailure) in
        try await notes.settle(task, as: progress)
      }
    default:
      return .malformed("not a task ask")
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
        return Self.refused("no_such_dispatch")
      }
      record = found
    } catch {
      return Self.refused("unreadable")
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
      return .completed(.recordUnreadable(Self.excerpt("\(error)")))
    }
    if record.completion != nil, let ending = record.ending {
      return .completed(.ended(ending))
    }
    if let fault = record.settlementFault {
      return .completed(.settlementFault(Self.excerpt(fault)))
    }
    if record.ending == nil, let journal = record.conversation, journal.phase == .awaiting,
       journal.turn > note.start.turn
    {
      return .completed(.awaitingInput(turn: journal.turn))
    }
    if let question = await questions.question(for: note.dispatch),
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
      return switch error {
      case .alreadyNoted: Self.refused("already_noted")
      case .unknown: Self.refused("unknown")
      case .alreadyEnded: Self.refused("already_ended")
      case .notAnEnding: Self.refused("not_an_ending")
      case .unwritable: Self.refused("unwritable")
      case .unreadable: Self.refused("unreadable")
      }
    }
  }

  /// Refusals are closed words: nothing a host sent is echoed in one.
  private static func refused(_ word: String) -> RegistryResult {
    .unavailable("task.\(word)")
  }

  private static func excerpt(_ text: String) -> String {
    String(text.prefix(512))
  }
}
