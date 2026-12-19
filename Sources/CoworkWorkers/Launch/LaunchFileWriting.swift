import CoworkContract
import CoworkRecords

/// Launch files must be recorded before materialization and recoverable by a
/// successor. Cleanup returns explicit notes about files it cannot prove it owns,
/// and one observed word for the standing carrier.
public protocol LaunchFileWriting: Sendable {
  func write(
    _ contents: String, to path: String, for id: DispatchID, role: LaunchFileRole,
  ) async throws
  func toolServerConfigPath(for id: DispatchID) -> String
  /// The directory this dispatch's standing carrier is written into. Cowork's
  /// own ground: one directory per dispatch, never inside a workspace.
  func standingDirectory(for id: DispatchID) -> String
  func removeAll(for id: DispatchID) async throws -> LaunchCleanup
}

public extension LaunchFileWriting {
  func write(_ contents: String, to path: String, for id: DispatchID) async throws {
    try await write(contents, to: path, for: id, role: .ordinary)
  }
}
