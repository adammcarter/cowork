import CoworkContract
import CoworkRecords

/// The persistence boundary shared by newly launched and inherited workers.
package protocol Settling: Sendable {
  /// Persists a stop decision before signalling. An earlier outcome wins.
  func decide(_ ending: Ending) async throws(SettlementFault) -> Bool
  func fail(_ fault: SettlementFault) async
  /// `containment` is a settlement fact of its own and never colours the
  /// ending. A path that ran no survey passes `.unchecked` rather than
  /// borrowing `clean` from having looked at nothing.
  func settle(
    _ ending: Ending,
    outputFault: OutputStoreFailure?,
    processObserved: Bool,
    containment: Containment,
    notes: [String],
  ) async
  func settled() async throws(SettlementFault) -> Ending
  /// What evidence still arriving says if it lands beneath a cancellation or
  /// a deadline that already stands. Said before settling; the settlement
  /// judges it against the same ending it writes, in the same step, so a stop
  /// claimed while the evidence was on its way never stands without it, and
  /// an ending that won on its own never carries it.
  func whenBeneathAStop(_ notes: [String]) async
}

package extension Settling {
  func settle(
    _ ending: Ending,
    processObserved: Bool = true,
    containment: Containment = .unchecked,
    notes: [String] = [],
  ) async {
    await settle(
      ending,
      outputFault: nil,
      processObserved: processObserved,
      containment: containment,
      notes: notes,
    )
  }
}
