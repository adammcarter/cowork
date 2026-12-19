import CoworkContract
import CoworkRecords
import Foundation

/// One dispatch in an in-memory ledger, started and settled the way the
/// launcher does it, with a dial for the times its endings carry. The
/// recording half of what WaitStage was: nothing here waits, parks or
/// notifies, so a conversation test needs no registry wait to stand on.
public struct DispatchStage: Sendable {
  public let records: MemoryRecordStore
  public let clock: ManualClock

  public init() {
    records = MemoryRecordStore()
    clock = ManualClock()
  }

  /// A dispatch the ledger holds and nobody has ended.
  @discardableResult
  public func started(seed: UInt64 = 1) async -> DispatchID {
    let id = RecordStage.mint(seed: seed)
    try? await records.create(RecordStage.record(id))
    return id
  }

  /// Settled the way the launcher settles: the ending written, then the
  /// completion.
  public func settle(_ id: DispatchID, _ ending: Ending) async {
    try? await records.end(id, with: ending)
    try? await records.complete(id, with: Completion(at: ending.at, processObserved: true))
  }

  public func ending(
    _ state: DispatchState,
    exitStatus: Int32? = nil,
    reason: String? = nil,
  ) -> Ending {
    Ending(state: state, at: clock.date, exitStatus: exitStatus, reason: reason)
  }
}
