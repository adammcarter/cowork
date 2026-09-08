import CoworkRecords

/// Launch files must be recorded before materialization and recoverable by a
/// successor. Cleanup returns explicit notes about files it cannot prove it owns.
public protocol LaunchFileWriting: Sendable {
  func write(_ contents: String, to path: String, for id: DispatchID) async throws
  func toolServerConfigPath(for id: DispatchID) -> String
  func removeAll(for id: DispatchID) async throws -> [String]
}
