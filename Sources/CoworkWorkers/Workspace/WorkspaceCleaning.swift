import CoworkRecords

/// The settlement obligation, separate from filesystem provisioning and process execution.
public protocol WorkspaceCleaning: Sendable {
  func clean(_ id: DispatchID, ending: Ending, processObserved: Bool) async throws -> [String]
}

public func workspaceCleanup(
  records: any RecordStoring,
  workspaces: any WorkspaceReclaiming,
  spawner: any ProcessSpawning,
  secrets: Set<String> = [],
  deadline: Duration = .seconds(60),
) -> any WorkspaceCleaning {
  WorkspaceCleanup(
    records: records,
    workspaces: workspaces,
    spawner: spawner,
    secrets: secrets,
    deadline: deadline,
  )
}
