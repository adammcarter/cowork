import CoworkRecords

/// The persistence boundary shared by newly launched and inherited workers.
package protocol Settling: Sendable {
  /// Persists a stop decision before signalling. An earlier outcome wins.
  func decide(_ ending: Ending) async throws(SettlementFault) -> Bool
  func fail(_ fault: SettlementFault) async
  func settle(
    _ ending: Ending, outputFault: OutputStoreFailure?, processObserved: Bool, notes: [String],
  ) async
  func settled() async throws(SettlementFault) -> Ending
}

package extension Settling {
  func settle(_ ending: Ending, processObserved: Bool = true, notes: [String] = []) async {
    await settle(ending, outputFault: nil, processObserved: processObserved, notes: notes)
  }
}
