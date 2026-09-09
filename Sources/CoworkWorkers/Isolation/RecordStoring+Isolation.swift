import CoworkRecords

extension RecordStoring {
  /// A sibling successor still using the same directory owns its fate too.
  func shouldRemoveIsolatedHome(for id: DispatchID) async throws -> Bool {
    guard let record = try await read(id) else { throw RecordStoreFailure.notFound(id) }
    guard record.continuation == nil else { return false }
    guard let home = record.launchFacts?.isolatedHome else { return true }
    let inventory = try await inventory()
    guard inventory.refusals.isEmpty else { return false }
    return !inventory.records.contains {
      $0.id != id && $0.launchFacts?.isolatedHome == home
        && ($0.completion == nil || ($0.startedAt > record.startedAt && $0.continuation != nil))
    }
  }
}
