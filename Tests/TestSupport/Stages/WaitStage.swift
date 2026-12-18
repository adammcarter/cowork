import CoworkRecords
import CoworkRegistry
import Foundation

/// Everything a waiting test needs, in memory: a ledger, a question watcher a
/// test speaks for, and a dial it turns. Nothing here touches a process, a
/// directory or the wall clock.
public struct WaitStage: Sendable {
  public let records: MemoryRecordStore
  public let questions: MockStatedQuestions
  public let clock: ManualClock
  /// The dial the settlement watch re-reads the ledger on, kept apart from
  /// `clock` so a bound's sleeper is the only one `clock` ever holds.
  public let rereads: ManualClock
  public let waits: Waits

  public init() {
    records = MemoryRecordStore()
    questions = MockStatedQuestions()
    clock = ManualClock()
    rereads = ManualClock()
    waits = Waits(records: records, questions: questions, clock: clock, rereading: rereads)
  }

  /// A dispatch the ledger holds and nobody has ended.
  @discardableResult
  public func started(seed: UInt64 = 1) async -> DispatchID {
    let id = Self.mint(seed: seed)
    try? await records.create(Self.record(id))
    return id
  }

  /// Settled the way the launcher settles: the ledger written first, then
  /// whoever is holding waiters told. Anything that released a waiter before
  /// the record was written would be waking callers onto a record about to
  /// change underneath them.
  public func settle(_ id: DispatchID, _ ending: Ending) async {
    try? await records.end(id, with: ending)
    try? await records.complete(id, with: Completion(at: ending.at, processObserved: true))
    await waits.settled(id, with: ending)
  }

  /// One wait held until its bound runs out, with the dial turned only once the
  /// waiter is actually on it: turning it while nobody is sleeping wakes nobody,
  /// and the tick is spent.
  public func elapse(_ id: DispatchID, bound: Duration) async -> Waited {
    let waiting = Task { await waits.wait(for: id, bound: bound) }
    await clock.advance(by: bound, onceParked: 1)
    return await waiting.value
  }

  public func ending(
    _ state: DispatchState,
    exitStatus: Int32? = nil,
    reason: String? = nil,
  ) -> Ending {
    Ending(state: state, at: clock.date, exitStatus: exitStatus, reason: reason)
  }

  public static func mint(seed: UInt64 = 1) -> DispatchID {
    var random = SeededGenerator(seed: seed)
    return DispatchID(minting: &random, at: seed)
  }

  public static func record(_ id: DispatchID) -> Record {
    Record(
      id: id,
      backend: "c",
      intent: "Prove waiting",
      origin: Origin(session: "s_1"),
      startedAt: Date(timeIntervalSince1970: 1_700_000_000),
    )
  }
}
