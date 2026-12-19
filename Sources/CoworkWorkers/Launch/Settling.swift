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
  /// The ending that already STANDS for this dispatch, if one has been
  /// claimed. Whoever is still producing evidence reads it to write beneath
  /// that ending rather than over it.
  func claimed() async -> Ending?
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
