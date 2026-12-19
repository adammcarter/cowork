import CoworkContract

/// Excludes other stores and processes from one dispatch's read-modify-write.
protocol DispatchExcluding: Sendable {
  func take(_ id: DispatchID) async throws(RecordStoreFailure) -> any DispatchLockHolding
}
