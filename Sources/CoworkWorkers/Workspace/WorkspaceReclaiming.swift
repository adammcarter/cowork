import CoworkContract
import CoworkRecords

/// Releases a recorded workspace identity; no authority over caller directories.
public protocol WorkspaceReclaiming: Sendable {
  func reclaim(_ workspace: WorkspaceLease) async throws
}
