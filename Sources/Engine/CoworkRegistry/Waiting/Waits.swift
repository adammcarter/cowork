import CoworkRecords
import CoworkWorkers
import Foundation

/// EVERY CALLER PARKED ON A DISPATCH, and the one place they are woken from.
///
/// ```
///   wait ──► already ended? ──────────────────────► the ending, at once
///        ──► a question outstanding? ────────────► the question, at once
///        ──► park ─┬── the settlement ───────────► the ending
///                  ├── the bound ────────────────► how long, and how often
///                  ├── a question arriving ──────► the question
///                  └── this caller giving up ────► gave up, and nothing else
/// ```
///
/// **Fed by the settlement path that already runs.** `Settler` is the one gate
/// every ending goes through — the record written, the output sealed, the files
/// removed — and it says so here when it is done. Keeping a second account of
/// how dispatches end would be two things to keep in step, and the day they
/// disagreed a caller would be handed an ending the records beside it deny.
///
/// **No polling and no threads.** A parked wait is a continuation; it does no
/// work at all until somebody settles the dispatch, asks it a question, turns
/// the clock, or gives up. A bound is a race against `Clock.sleep` rather than
/// a loop around a check, so the clock a test hands in drives it and a fortnight
/// passes in a millisecond.
public actor Waits: Waiting, SettlementWatching, QuestionNoticing {
  /// One wait, parked. Found again by its TICKET and never by its dispatch:
  /// many callers wait on one piece of work, each is released exactly once, and
  /// the one that gives up has to be given back without disturbing the others.
  private struct Parked {
    let id: DispatchID
    let continuation: CheckedContinuation<Waited, Never>
  }

  private let records: any RecordStoring
  private let questions: any QuestionWatching
  private let clock: any Clock<Duration>

  private var parked: [UInt64: Parked] = [:]
  private var nextTicket: UInt64 = 0
  /// How many waits on each dispatch have run to their bound. Let go when the
  /// dispatch settles, so nothing about finished work is carried forward.
  private var ranOut: [DispatchID: Int] = [:]

  public init(
    records: any RecordStoring,
    questions: any QuestionWatching = NoQuestions(),
    clock: any Clock<Duration> = ContinuousClock(),
  ) {
    self.records = records
    self.questions = questions
    self.clock = clock
  }

  /// How many callers are parked right now. What a person — and a test — reads
  /// to know what this is holding.
  public var parkedCount: Int {
    parked.count
  }

  public func wait(for id: DispatchID, bound: Duration) async -> Waited {
    /// A bound that is not a length of time is refused rather than read as zero
    /// or as forever. Both of those are somebody's whole afternoon, and neither
    /// is what they asked for.
    guard bound >= .zero else { return .badBound(bound) }
    guard let record = await recorded(id) else { return .noSuchDispatch(id) }
    /// Nothing about an ended dispatch will ever change, so there is nothing to
    /// wait for and nothing is parked.
    if let ending = record.ending {
      return .ended(ending)
    }
    /// THE CLAUSE THE RECORD CANNOT SUPPLY. A worker that has asked its caller
    /// something is still `running`, so a wait trusting the record alone would
    /// sleep to its ceiling on work that was never going to move: the child
    /// waits for the parent, the parent waits for the child.
    if let question = await questions.question(for: id) {
      return .askedItsCaller(question)
    }

    nextTicket += 1
    let ticket = nextTicket
    /// The bound, as a race rather than a loop. Isolated to this actor, so it
    /// lands as an ordinary turn behind whatever else is in flight: a bound
    /// running concurrently with a settlement would be two claims on one
    /// waiter's continuation, and resuming one twice traps.
    let bounding = Task { [self] in
      try? await clock.sleep(for: bound)
      expire(ticket, of: id, after: bound)
    }
    let waited = await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Waited, Never>) in
        /// Gone before the registration, which the handler below cannot catch:
        /// it runs on this actor and this body is running on it now, so a
        /// cancellation it enqueued could not have interleaved.
        guard !Task.isCancelled else {
          return continuation.resume(returning: .gaveUp)
        }
        parked[ticket] = Parked(id: id, continuation: continuation)
        /// THE LOST WAKEUP, closed. Reading the record above was a suspension,
        /// and a settlement landing inside it found nobody registered — after
        /// which this caller would sleep out its whole bound on work that had
        /// finished. Asked once, now that the ticket exists: either the
        /// settlement arrives after this registration and wakes it, or it
        /// arrived before and the ledger already says so.
        Task { await self.releaseIfSettled(ticket) }
      }
    } onCancel: {
      /// An ordinary turn on this actor, for the reason the bound gives: two
      /// claims on one continuation is a trap, not a wrong answer.
      Task { await self.giveUp(ticket) }
    }
    bounding.cancel()
    return waited
  }

  /// Said by the settlement path when a dispatch is done with. Every caller
  /// parked on it is released, once each.
  public func settled(_ id: DispatchID, with ending: Ending) async {
    /// The ending as the LEDGER holds it. Told one thing and holding another,
    /// the ledger wins: a caller must never be handed an ending the records
    /// beside it disagree with. What the settlement said is the fallback, for a
    /// ledger that would not take the write.
    let held = await recorded(id)?.ending ?? ending
    ranOut[id] = nil
    for (ticket, wait) in parked where wait.id == id {
      parked[ticket] = nil
      wait.continuation.resume(returning: .ended(held))
    }
  }

  /// Said when a worker stops to ask its caller something. Everybody parked on
  /// it is released at once and told what is wanted.
  public func asked(_ id: DispatchID, _ question: Question) {
    for (ticket, wait) in parked where wait.id == id {
      parked[ticket] = nil
      wait.continuation.resume(returning: .askedItsCaller(question))
    }
  }

  // MARK: - Inside

  private func expire(_ ticket: UInt64, of id: DispatchID, after bound: Duration) {
    /// Only if this ticket is still parked. A bound that fires after the
    /// settlement, the question or the caller has already answered this wait
    /// finds nobody, and that is the end of it — including the count, which
    /// must record waits that RAN OUT and not bounds that were merely set.
    guard let wait = parked.removeValue(forKey: ticket) else { return }
    let count = (ranOut[id] ?? 0) + 1
    ranOut[id] = count
    wait.continuation.resume(returning: .boundElapsed(after: bound, waitsRunOut: count))
  }

  private func giveUp(_ ticket: UInt64) {
    /// This ONE waiter, given back. Nothing is written, no ending is invented
    /// and no other waiter is disturbed.
    guard let wait = parked.removeValue(forKey: ticket) else { return }
    wait.continuation.resume(returning: .gaveUp)
  }

  private func releaseIfSettled(_ ticket: UInt64) async {
    guard let waiting = parked[ticket] else { return }
    guard let ending = await recorded(waiting.id)?.ending else { return }
    guard let wait = parked.removeValue(forKey: ticket) else { return }
    wait.continuation.resume(returning: .ended(ending))
  }

  private func recorded(_ id: DispatchID) async -> Record? {
    do {
      return try await records.read(id)
    } catch {
      return nil
    }
  }
}
