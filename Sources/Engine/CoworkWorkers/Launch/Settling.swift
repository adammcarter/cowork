import CoworkRecords

/// The persistence boundary shared by newly launched and inherited workers.
package protocol Settling: Sendable {
  func settle(_ ending: Ending, outputFault: OutputStoreFailure?) async
  func settled() async throws(SettlementFault) -> Ending
}

package extension Settling {
  func settle(_ ending: Ending) async {
    await settle(ending, outputFault: nil)
  }
}
