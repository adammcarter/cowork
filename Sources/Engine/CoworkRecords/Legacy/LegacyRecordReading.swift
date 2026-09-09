/// Read-only history. Legacy workers remain owned by the legacy daemon.
public protocol LegacyRecordReading: Sendable {
  func read(_ id: DispatchID) async throws(RecordStoreFailure) -> Record?
  func inventory() async throws(RecordStoreFailure) -> RecordInventory
}

public extension LegacyRecordReading {
  func list() async throws(RecordStoreFailure) -> [Record] {
    try await inventory().records
  }
}
