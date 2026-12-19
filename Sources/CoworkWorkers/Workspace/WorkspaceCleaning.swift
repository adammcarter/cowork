import CoworkContract
import CoworkRecords

/// The settlement obligation, separate from filesystem provisioning and process execution.
public protocol WorkspaceCleaning: Sendable {
  /// `containment` holds teardown back: a directory a worker has run in is not
  /// removed while anything of that worker may still be alive in it.
  func clean(
    _ id: DispatchID,
    ending: Ending,
    processObserved: Bool,
    containment: Containment,
  ) async throws -> [String]
}

public func workspaceCleanup(
  records: any RecordStoring,
  workspaces: any WorkspaceReclaiming,
  spawner: any ProcessSpawning,
  secrets: Set<String> = [],
  deadline: Duration = .seconds(60),
  clock: any Clock<Duration> = ContinuousClock(),
) -> any WorkspaceCleaning {
  WorkspaceCleanup(
    records: records,
    workspaces: workspaces,
    spawner: spawner,
    secrets: secrets,
    deadline: deadline,
    clock: clock,
  )
}
