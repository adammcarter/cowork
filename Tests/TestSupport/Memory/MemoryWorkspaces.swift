import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation

public actor MemoryWorkspaces: WorkspaceProvisioning {
  public private(set) var created: [WorkspaceLease] = []
  public private(set) var reclaimed: [WorkspaceLease] = []
  private var failsReclaim = false
  public init() {}
  public func refuseReclaim() {
    failsReclaim = true
  }

  public func provision(for id: DispatchID) throws -> WorkspaceLease {
    let lease = WorkspaceLease(
      path: "/workspaces/\(id.value)",
      device: 1,
      inode: UInt64(created.count + 1),
    )
    created.append(lease)
    return lease
  }

  public func reclaim(_ lease: WorkspaceLease) throws {
    if failsReclaim {
      throw CocoaError(.fileWriteNoPermission)
    }
    reclaimed.append(lease)
  }
}
