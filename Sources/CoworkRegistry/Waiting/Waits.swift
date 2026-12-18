import CoworkFailures
import CoworkRecords
import CoworkWorkers

/// One registration owns the continuation for the entire call, including disk
/// and question lookups. Notifications, deadlines and cancellation all remove
/// that same ticket, so only one can answer it.
public actor Waits: Waiting, SettlementWatching, QuestionNoticing {
  private struct Parked {
    let id: DispatchID
    let continuation: CheckedContinuation<Waited, Never>
  }

  private let records: any RecordStoring
  private let questions: any QuestionWatching
  private let clock: any Clock<Duration>
  private let rereading: any Clock<Duration>
  private var parked: [UInt64: Parked] = [:]
  private var nextTicket: UInt64 = 0
  private var ranOut: [DispatchID: Int] = [:]
  private var faults: [DispatchID: SettlementFault] = [:]
  private var persisting: Set<DispatchID> = []
  private var watching: [DispatchID: Task<Void, Never>] = [:]

  public init(
    records: any RecordStoring,
    questions: any QuestionWatching = NoQuestions(),
    clock: any Clock<Duration> = ContinuousClock(),
    rereading: any Clock<Duration> = ContinuousClock(),
  ) {
    self.records = records
    self.questions = questions
    self.clock = clock
    self.rereading = rereading
  }

  public var parkedCount: Int {
    parked.count
  }

  public func wait(for id: DispatchID, bound: Duration) async -> Waited {
    guard bound >= .zero else { return .badBound(bound) }
    return await register(id, bound: bound, clock: clock)
  }

  private func register<C: Clock>(
    _ id: DispatchID,
    bound: Duration,
    clock: C,
  ) async -> Waited where C.Duration == Duration {
    let deadline = clock.now.advanced(by: bound)
    nextTicket += 1
    let ticket = nextTicket
    var looking: Task<Void, Never>?
    var bounding: Task<Void, Never>?
    let answer = await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Waited, Never>) in
        guard !Task.isCancelled else { return continuation.resume(returning: .gaveUp) }
        parked[ticket] = Parked(id: id, continuation: continuation)
        looking = Task { await self.lookup(ticket, bound: bound) }
        if bound > .zero {
          bounding = Task {
            do { try await clock.sleep(until: deadline, tolerance: nil) } catch { return }
            guard !Task.isCancelled else { return }
            self.expire(ticket, after: bound)
          }
        }
      }
    } onCancel: {
      Task { await self.release(ticket, with: .gaveUp) }
    }
    // An uncooperative lookup cannot hold the caller in a structured task group.
    // Its eventual result is discarded because the ticket is no longer parked.
    looking?.cancel()
    bounding?.cancel()
    return answer
  }

  private func lookup(_ ticket: UInt64, bound: Duration) async {
    guard let waiting = parked[ticket] else { return }
    let id = waiting.id
    let record: Record?
    do {
      record = try await records.read(id)
    } catch {
      return release(ticket, with: .recordUnreadable(error))
    }
    guard parked[ticket] != nil else { return }
    guard let record else { return release(ticket, with: .noSuchDispatch(id)) }
    if let answer = outcome(record) {
      return release(ticket, with: answer)
    }
    if bound > .zero {
      watch(id)
    }
    if persisting.contains(id) {
      if bound == .zero {
        expire(ticket, after: bound)
      }
      return
    }
    if let question = await questions.question(for: id) {
      return release(ticket, with: .askedItsCaller(question))
    }
    if bound == .zero {
      expire(ticket, after: bound)
    }
  }

  /// Durable completion supersedes both a prior fault and an in-memory write
  /// in progress. A fresh Registry reads the same fact as an existing one.
  private func outcome(_ record: Record) -> Waited? {
    if record.completion != nil, let ending = record.ending {
      faults[record.id] = nil
      persisting.remove(record.id)
      return .ended(ending)
    }
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#fault-matched-by-word
    // The record holds the fault's word (an old record, its text): the fault
    // this registry saw is answered when it says that word.
    if let stored = record.settlementFault {
      let fault = faults[record.id]
      return .settlementFault(fault?.word
        .text == stored ? fault ?? .persisted(stored) : .persisted(stored))
    }
    // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#fault-matched-by-word
    if let fault = faults[record.id] {
      return .settlementFault(fault)
    }
    if record.ending == nil, !persisting.contains(record.id),
       let journal = record.conversation, journal.phase == .awaiting
    {
      return .awaitingInput(turn: journal.turn)
    }
    return nil
  }

  /// One suspension per dispatch watches settlement by another owner. Local
  /// notifications still wake waiters immediately; disk remains the authority.
  /// It re-reads every 25 ms of `rereading`, the real clock unless a test
  /// turns one of its own.
  private func watch(_ id: DispatchID) {
    guard watching[id] == nil else { return }
    watching[id] = Task { [rereading] in
      while !Task.isCancelled {
        do { try await rereading.sleep(for: .milliseconds(25)) } catch { return }
        await refresh(id)
      }
    }
  }

  private func refresh(_ id: DispatchID) async {
    do {
      guard let record = try await records.read(id) else {
        return releaseAll(id, with: .noSuchDispatch(id))
      }
      if let answer = outcome(record) {
        releaseAll(id, with: answer)
      } else if record.ending == nil, let question = await questions.question(for: id) {
        releaseAll(id, with: .askedItsCaller(question))
      }
    } catch { releaseAll(id, with: .recordUnreadable(error)) }
  }

  public func settling(_ id: DispatchID) {
    persisting.insert(id)
  }

  public func settled(_ id: DispatchID, with _: Ending) async {
    do {
      guard let record = try await records.read(id), record.completion != nil,
            let ending = record.ending
      else {
        return faulted(
          id,
          with: .completion(.unwritable(id, "settlement notification has no durable completion")),
        )
      }
      faults[id] = nil
      ranOut[id] = nil
      persisting.remove(id)
      releaseAll(id, with: .ended(ending))
    } catch {
      faulted(id, with: .ending(error))
    }
  }

  public func faulted(_ id: DispatchID, with fault: SettlementFault) {
    faults[id] = fault
    persisting.remove(id)
    ranOut[id] = nil
    releaseAll(id, with: .settlementFault(fault))
  }

  public func awaitingInput(_ id: DispatchID, turn _: Int) async {
    // Re-read the authority: a reply or settlement may have overtaken this notification.
    await refresh(id)
  }

  public func asked(_ id: DispatchID, _ question: Question) {
    releaseAll(id, with: .askedItsCaller(question))
  }

  private func expire(_ ticket: UInt64, after bound: Duration) {
    guard let waiting = parked[ticket] else { return }
    let count = (ranOut[waiting.id] ?? 0) + 1
    ranOut[waiting.id] = count
    release(ticket, with: .boundElapsed(after: bound, waitsRunOut: count))
  }

  private func releaseAll(_ id: DispatchID, with answer: Waited) {
    for (ticket, waiting) in parked where waiting.id == id {
      release(ticket, with: answer)
    }
  }

  private func release(_ ticket: UInt64, with answer: Waited) {
    guard let waiting = parked.removeValue(forKey: ticket) else { return }
    if !parked.values.contains(where: { $0.id == waiting.id }) {
      watching.removeValue(forKey: waiting.id)?.cancel()
    }
    waiting.continuation.resume(returning: answer)
  }
}
