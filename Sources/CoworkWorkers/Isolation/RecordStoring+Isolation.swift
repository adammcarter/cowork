import CoworkContract
import CoworkRecords

extension RecordStoring {
  /// A sibling successor still using the same directory owns its fate too.
  func shouldRemoveIsolatedHome(for id: DispatchID) async throws -> Bool {
    guard let record = try await read(id) else { throw RecordStoreFailure.notFound(id) }
    guard record.continuation == nil else { return false }
    guard let home = record.launchFacts?.isolatedHome else { return true }
    let inventory = try await inventory()
    guard inventory.refusals.isEmpty else { return false }
    return !inventory.records.contains { other in
      guard other.id != id, other.launchFacts?.isolatedHome == home else { return false }
      // A launch that never spawned did not consume an older retained continuation.
      let retained = other.continuation != nil
      let successor = other.startedAt > record.startedAt
      return other.completion == nil || (retained && (successor || record.pid == nil))
    }
  }
}
