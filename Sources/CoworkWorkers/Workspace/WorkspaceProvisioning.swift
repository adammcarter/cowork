import CoworkContract
import CoworkRecords
import Foundation

/// Creates and reclaims only workspace identities it owns. Existing directories
/// are never adopted, and replacement identities are never deleted.
public protocol WorkspaceProvisioning: WorkspaceReclaiming {
  func provision(for id: DispatchID) async throws -> WorkspaceLease
}

public func workspaceProvisioner(root: URL) -> any WorkspaceProvisioning {
  FileWorkspaces(root: root)
}
