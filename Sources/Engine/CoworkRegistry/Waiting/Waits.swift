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
  private var parked: [UInt64: Parked] = [:]
  private var nextTicket: UInt64 = 0
  private var ranOut: [DispatchID: Int] = [:]
  private var faults: [DispatchID: SettlementFault] = [:]
  private var persisting: Set<DispatchID> = []

  public init(
    records: any RecordStoring,
    questions: any QuestionWatching = NoQuestions(),
    clock: any Clock<Duration> = ContinuousClock(),
  ) {
    self.records = records
    self.questions = questions
    self.clock = clock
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
    if let fault = faults[id] {
      return release(ticket, with: .settlementFault(fault))
    }
    let record: Record?
    do {
      record = try await records.read(id)
    } catch {
      return release(ticket, with: .recordUnreadable(error))
    }
    guard parked[ticket] != nil else { return }
    guard let record else { return release(ticket, with: .noSuchDispatch(id)) }
    if persisting.contains(id) {
      if bound == .zero {
        expire(ticket, after: bound)
      }
      return
    }
    if let ending = record.ending {
      return release(ticket, with: .ended(ending))
    }
    if let question = await questions.question(for: id) {
      return release(ticket, with: .askedItsCaller(question))
    }
    if bound == .zero {
      expire(ticket, after: bound)
    }
  }

  public func settling(_ id: DispatchID) {
    persisting.insert(id)
  }

  public func settled(_ id: DispatchID, with _: Ending) async {
    do {
      guard let ending = try await records.read(id)?.ending else {
        return faulted(
          id,
          with: .ending(.unwritable(id, "settlement notification has no recorded ending")),
        )
      }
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
    parked.removeValue(forKey: ticket)?.continuation.resume(returning: answer)
  }
}
