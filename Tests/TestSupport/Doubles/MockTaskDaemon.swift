import CoworkConfig
import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Foundation

/// A daemon that launches one dispatch and keeps task notes the way the real
/// one does, with every fact the test needs turned by hand: what the note
/// reckons, whether a cancel is refused, whether the daemon is there at all.
public actor MockTaskDaemon: DaemonCalling, Changing {
  public nonisolated let changes = Tally()
  public private(set) var record: Record {
    didSet { changes.add("changed") }
  }

  /// Every launch asked for, a start's or a resume's, in the order it came.
  public private(set) var launched: [LaunchRequest] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var notes: [String: TaskNote] = [:] {
    didSet { changes.add("changed") }
  }

  /// Every ask's name, in the order it came.
  public private(set) var asks: [String] = [] {
    didSet { changes.add("changed") }
  }

  /// What the next read of each task reckons it as, while it reads working.
  private var reckoning: TaskProgress = .working
  /// What a plain wait on the dispatch answers, for the same thing reckoned.
  private var waited: Waited = .boundElapsed(after: .seconds(1), waitsRunOut: 1)
  /// How many messages the dispatch's conversation holds; none means it is
  /// not a conversation.
  private var messages: Int?
  /// The dispatch id each ask about a dispatch named, in the order it came.
  public private(set) var addressed: [String] = [] {
    didSet { changes.add("changed") }
  }

  /// Each acknowledgement as `<dispatch id>#<count>`, in the order it came.
  public private(set) var shown: [String] = [] {
    didSet { changes.add("changed") }
  }

  private var refusingLaunch = false
  private var refusingConversation = false
  private var refusingCancel = false
  private var disowned = false
  private var settlingOnCancel = false
  private var gone = false
  /// What the kernel says as the wire breaks, once the daemon has gone.
  private var breaking: WireFault = .theFarEndHasGone
  /// What the daemon greets the session with.
  private var greeting: Greeting = .serving(notes: [], resuming: [])
  /// What the worker does between the delivery and the note, if anything.
  private var gap: Gap?
  /// The question the worker has asked and nobody answered yet.
  private var asked: Question?
  /// The turn the worker ended and waits for a reply to.
  private var awaiting: Int?
  /// What the session's roles ask answers, once staged.
  private var roles: RoleSnapshot?
  /// Every ask's name, counted where a test can wait on it.
  private nonisolated let tally = Tally()
  /// Whether a note asked for is held unwritten until released.
  private var holdingNotes = false
  /// The note asks held so far, each waiting to be written.
  private var heldNotes: [CheckedContinuation<Void, Never>] = [] {
    didSet { changes.add("changed") }
  }

  public init() {
    record = Record(
      id: Self.dispatch,
      backend: "backend",
      intent: "Watch me",
      origin: ToolsRig.hello.origin,
      startedAt: Date(timeIntervalSince1970: 0),
      pid: 4242,
    )
  }

  /// The daemon refuses every launch: a start's and a resume's.
  public func refuseLaunch() {
    refusingLaunch = true
  }

  /// The daemon refuses every reply and answer, as it does one to a question
  /// no longer asked.
  public func refuseConversation() {
    refusingConversation = true
  }

  /// The daemon refuses to stop the dispatch at all, as it does a worker no
  /// longer live: by its task or by its id.
  public func refuseCancel() {
    refusingCancel = true
  }

  /// This session does not own the dispatch, as after a reconnect under a new
  /// label: a cancel by dispatch id is refused, a stop by task id is not.
  public func disown() {
    disowned = true
  }

  /// A read of the note lands while the cancel is under way, as the watch's
  /// own poll can on the real daemon: the note settles on the dispatch's
  /// cancelled ending before the canceller gets to end it.
  public func settleOnCancel() {
    settlingOnCancel = true
  }

  /// The daemon goes: every ask from now on fails as a broken wire.
  public func leave() {
    gone = true
  }

  /// The wire breaks under the daemon, the kernel saying `reason` as it
  /// refuses every ask from now on.
  public func leave(saying reason: String) {
    breaking = .theKernelRefused(reason)
    gone = true
  }

  /// The daemon will not take the session, and greets it with `refusal`.
  public func refuseSession(_ refusal: Greeting) {
    greeting = refusal
  }

  /// The dispatch comes to `result`: the next read of a working note says so.
  public func reckon(_ result: TaskResult) {
    switch result {
    case let .ended(ending):
      record.ending = ending
      waited = .ended(ending)
    case let .askedItsCaller(number, text):
      waited = .askedItsCaller(Question(number: number, text: text))
    case let .awaitingInput(turn):
      waited = .awaitingInput(turn: turn)
    default:
      break
    }
    reckoning = .completed(result)
  }

  /// What the dispatch's completion surveyed, read back on every status.
  public func complete(_ completion: Completion) {
    record.completion = completion
  }

  /// The worker does `gap` after a reply or a launch is delivered and before
  /// its task is noted: the window a fast worker can land in.
  public func inTheGap(_ gap: Gap) {
    self.gap = gap
  }

  /// The dispatch is a conversation holding `count` messages.
  public func converse(messages count: Int) {
    messages = count
  }

  /// A note this daemon kept from before, as one kept across a restart.
  public func keep(_ note: TaskNote) {
    notes[note.task.value] = note
  }

  /// The roles the session's roles ask answers with, refusals included.
  public func stageRoles(_ snapshot: RoleSnapshot) {
    roles = snapshot
  }

  public func count(_ name: String) -> Int {
    asks.count { $0 == name }
  }

  /// Returns once `name` has been asked `times` times, or once this task is
  /// cancelled.
  public nonisolated func asked(
    _ name: String,
    times: Int,
  ) async {
    await tally.reach(name, times)
  }

  public func attach(_: SessionHello) -> Greeting {
    greeting
  }

  public func call(_ ask: SessionAsk) async throws -> RegistryResult {
    asks.append(Self.name(ask))
    tally.add(Self.name(ask))
    guard !gone else { throw breaking }
    if let named = Self.addressed(by: ask) {
      addressed.append(named)
    }
    if case .noteTask = ask, holdingNotes {
      await withCheckedContinuation { heldNotes.append($0) }
    }
    return task(ask) ?? diagnosed(ask) ?? dispatch(ask)
  }

  public func close() {}

  /// What a session's diagnostics read: the one dispatch as it stands, and
  /// the staged roles.
  private func diagnosed(_ ask: SessionAsk) -> RegistryResult? {
    switch ask {
    case .list:
      .listed(token: "snap", records: [record], nextOffset: nil, refusals: [])
    case .sessionRoles:
      roles.map(RegistryResult.sessionRoles)
    default:
      nil
    }
  }

  private func dispatch(_ ask: SessionAsk) -> RegistryResult {
    switch ask {
    case .startCorrelated, .followUp:
      return launch(ask)
    case let .conversation(_, _, command):
      return conversed(command)
    case .status:
      return .status(record)
    case .conversationStatus:
      return conversation()
    case .wait:
      return .waited(waited)
    case .output, .list:
      return read(ask)
    case let .showed(_, id, count):
      shown.append("\(id.value)#\(count)")
      return .conversationStatus(ConversationView(
        journal: ConversationJournal(),
        unreadMessages: 0,
        driverAvailable: false,
        transferFailed: false,
      ))
    case .cancelCorrelated:
      guard !refusingCancel, !disowned else {
        return .failed(DaemonRefusal.cancelNotOwned.said)
      }
      return cancelled()
    default:
      return .failed(DaemonRefusal.requestMalformed("not staged").said)
    }
  }

  private func task(_ ask: SessionAsk) -> RegistryResult? {
    switch ask {
    case let .noteTask(_, task, dispatch, watch, start):
      return noted(task, dispatch: dispatch, watch: watch, from: start)
    case let .readTask(_, task):
      guard var note = notes[task] else { return .failed(DaemonRefusal.taskUnknown.said) }
      if !note.progress.isTerminal, let progress = reckoned(note) {
        note.progress = progress
        notes[task] = note
      }
      return .taskNote(note)
    case let .endTask(_, task, progress):
      return settle(task, as: progress)
    case let .stopTask(_, task):
      guard notes[task] != nil else { return .failed(DaemonRefusal.taskUnknown.said) }
      guard !refusingCancel else {
        return .failed(DaemonRefusal.cancelNotLive.said)
      }
      return cancelled()
    default:
      return nil
    }
  }

  /// A note made the way the real keeper makes one, after whatever the worker
  /// did in the gap.
  private func noted(
    _ task: String,
    dispatch: DispatchID,
    watch: TaskWatch,
    from anchored: WatchStart?,
  ) -> RegistryResult {
    guard let id = TaskID(task) else { return .failed(DaemonRefusal.taskMalformedID.said) }
    landGap()
    let reckoned = switch watch {
    case .launch, .wait: WatchStart()
    case .reply, .resume: WatchStart(question: asked?.number ?? 0, turn: awaiting ?? 0)
    }
    let start = anchored ?? reckoned
    let note = notes[task] ?? TaskNote(
      task: id,
      dispatch: dispatch,
      watch: watch,
      start: start,
      session: ToolsRig.hello.origin.session,
      createdAt: Date(timeIntervalSince1970: 1000),
    )
    notes[task] = note
    return .taskNote(note)
  }

  private func landGap() {
    switch gap {
    case let .asks(question):
      asked = question
      waited = .askedItsCaller(question)
    case let .endsTurn(turn):
      awaiting = turn
      waited = .awaitingInput(turn: turn)
    case nil:
      break
    }
    gap = nil
  }

  private func cancelled() -> RegistryResult {
    let ending = Ending(state: .cancelled, at: Date(timeIntervalSince1970: 2000))
    record.ending = ending
    if settlingOnCancel {
      for (task, note) in notes where !note.progress.isTerminal {
        notes[task]?.progress = .completed(.ended(ending))
      }
    }
    return .status(record)
  }

  /// A start or a resume, launched: a start is the one dispatch, a resume
  /// its follow-up.
  private func launch(_ ask: SessionAsk) -> RegistryResult {
    guard !refusingLaunch else { return .failed(DaemonRefusal.launchRefused.said) }
    switch ask {
    case let .startCorrelated(_, launch, _):
      launched.append(launch)
      return .started(record.id)
    case let .followUp(_, _, launch):
      launched.append(launch)
      return .followedUp(Self.followUp)
    default:
      return .failed(DaemonRefusal.requestMalformed("not a launch").said)
    }
  }

  /// A reply or an answer, delivered: the turn moves on after a reply.
  private func conversed(_ command: ConversationCommand) -> RegistryResult {
    guard !refusingConversation else { return .failed(ConversationFailure.notAsking.said) }
    var journal = ConversationJournal()
    journal.turn = 1
    journal.phase = .running
    if case let .reply(expected, _) = command {
      journal.turn = expected + 1
    }
    return .conversation(journal)
  }

  private func conversation() -> RegistryResult {
    guard let messages else { return .failed(ConversationFailure.notConversation.said) }
    var journal = ConversationJournal()
    journal.turn = 1
    journal.phase = .awaiting
    journal.messages = (0 ..< messages).map { ConversationMessage(text: "message \($0)") }
    return .conversationStatus(ConversationView(
      journal: journal,
      unreadMessages: messages,
      driverAvailable: true,
      transferFailed: false,
    ))
  }

  /// What a read settles a working note as: the record's ending first, then a
  /// turn ended or a question asked since the note's start, as the real
  /// keeper reckons, then whatever the test reckoned.
  private func reckoned(_ note: TaskNote) -> TaskProgress? {
    if let ending = record.ending {
      return .completed(.ended(ending))
    }
    if let awaiting, awaiting > note.start.turn {
      return .completed(.awaitingInput(turn: awaiting))
    }
    if let asked, asked.number > note.start.question {
      return .completed(.askedItsCaller(number: asked.number, text: asked.text))
    }
    return reckoning.isTerminal ? reckoning : nil
  }

  private func settle(_ task: String, as progress: TaskProgress) -> RegistryResult {
    guard let note = notes[task] else { return .failed(DaemonRefusal.taskUnknown.said) }
    do {
      let settled = try note.settled(as: progress)
      notes[task] = settled
      return .taskNote(settled)
    } catch {
      return .failed(TaskNoteFailure.alreadyEnded(note).said)
    }
  }
}

public extension MockTaskDaemon {
  static var dispatch: DispatchID {
    var generator = SeededGenerator(seed: 7)
    return DispatchID(minting: &generator, at: 7)
  }

  /// The dispatch a resume of `dispatch` launches.
  static var followUp: DispatchID {
    var generator = SeededGenerator(seed: 8)
    return DispatchID(minting: &generator, at: 8)
  }

  /// Every note asked for from now on is held, unwritten and unanswered,
  /// until `releaseNotes`: a write the daemon is slow to make.
  func holdNotes() {
    holdingNotes = true
  }

  /// Writes and answers every held note, and holds no more.
  func releaseNotes() {
    holdingNotes = false
    let held = heldNotes
    heldNotes = []
    for note in held {
      note.resume()
    }
  }

  /// Whether a note ask is being held now.
  var isHoldingANote: Bool {
    !heldNotes.isEmpty
  }
}

private extension MockTaskDaemon {
  /// A page of the dispatch's output, or a listing of it when the filter
  /// names it or nothing.
  func read(_ ask: SessionAsk) -> RegistryResult {
    if case let .list(_, filter, _, _, _) = ask {
      let matching = filter.id.map { $0 == record.id } ?? true
      return .listed(
        token: "",
        records: matching ? [record] : [],
        nextOffset: nil,
        refusals: [],
      )
    }
    return .output(OutputPage(
      bytes: Data("said".utf8),
      offset: 0,
      nextOffset: nil,
      droppedBytes: 0,
      sealed: true,
    ))
  }

  /// The dispatch an ask names, whichever way it spells it.
  static func addressed(by ask: SessionAsk) -> String? {
    switch ask {
    case let .status(_, id), let .wait(_, id, _): id
    case let .output(_, id, _, _, _, _), let .cancelCorrelated(_, id), let .conversation(_, id, _),
         let .conversationStatus(_, id): id.value
    case let .followUp(_, predecessor, _): predecessor.value
    case let .list(_, filter, _, _, _): filter.id?.value
    default: nil
    }
  }

  static func name(_ ask: SessionAsk) -> String {
    let spelled = String(describing: ask)
    return String(spelled.prefix { $0 != "(" })
  }
}
