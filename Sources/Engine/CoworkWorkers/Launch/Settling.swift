import CoworkRecords

/// The persistence boundary shared by newly launched and inherited workers.
package protocol Settling: Sendable {
  func settle(_ ending: Ending) async
  func settled() async throws(SettlementFault) -> Ending
}
