import CoworkContract
import CoworkRecords
import Foundation

/// Recovery uses the location recorded at birth, including an injected root.
/// The filesystem service still verifies the leaf and inode before deletion.
struct RecordedWorkspaces: WorkspaceReclaiming {
  func reclaim(_ workspace: WorkspaceLease) async throws {
    let root = URL(filePath: workspace.path).deletingLastPathComponent()
    try await workspaceProvisioner(root: root).reclaim(workspace)
  }
}
