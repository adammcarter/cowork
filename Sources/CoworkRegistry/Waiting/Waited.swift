import CoworkRecords
import CoworkWorkers

/// WHY ONE WAIT CAME BACK, which is a different question from what the record
/// says.
///
/// A live dispatch on the other side of a wait may mean the bound ran out, or
/// may mean the worker has stopped and wants its caller — the same state, two
/// entirely different things learned. Only the call knows which, so the call
/// says which, and a caller reading a record beside this can never mistake a
/// ceiling for a result.
public enum Waited: Codable, Equatable, Sendable {
  /// It ended, and this is the ending the ledger holds.
  case ended(Ending)
  /// The bound elapsed whole without the dispatch settling, and how many waits
  /// on this dispatch have now done so, counting this one. The count is what
  /// makes a second wait worth making: one is a hope confirmed once, and the
  /// second is the fact that this worker is outlasting the calls asking about
  /// it.
  case boundElapsed(after: Duration, waitsRunOut: Int)
  /// The worker stopped to ask its caller something. It is still running — it
  /// holds its process and its context — so nothing about the record would say
  /// so, and a wait that slept on it would be the deadlock with one extra step.
  case askedItsCaller(Question)
  /// A completed interactive turn is ready for a reply using this turn id.
  case awaitingInput(turn: Int)
  /// The ledger has no record of this id. Refused by name rather than parked on
  /// work that will never settle, and never dressed up as an ending: a caller
  /// told its mistyped id "failed" will go looking for a worker that never
  /// existed.
  case noSuchDispatch(DispatchID)
  /// A record read failed; this does not mean the dispatch is absent.
  case recordUnreadable(RecordStoreFailure)
  /// Persistence failed; the associated fault makes no claim of a durable ending.
  case settlementFault(SettlementFault)
  /// A bound that is not a length of time. Refused by name rather than quietly
  /// read as zero or as forever, both of which are somebody's whole afternoon.
  case badBound(Duration)
  /// The task doing the waiting was cancelled. Nothing about the dispatch
  /// changed: giving up on a wait stops nothing and disturbs nobody else
  /// waiting on the same work.
  case gaveUp
}
