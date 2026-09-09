import CoworkRecords
import Foundation

struct WorkspaceCleanup: WorkspaceCleaning {
  let records: any RecordStoring
  let workspaces: any WorkspaceReclaiming
  let spawner: any ProcessSpawning
  var secrets: Set<String> = []
  var deadline: Duration = .seconds(60)

  func clean(_ id: DispatchID, ending: Ending, processObserved: Bool) async throws -> [String] {
    guard let record = try await records.read(id), let facts = record.launchFacts,
          let workspace = facts.provisionedWorkspace else { return [] }
    guard processObserved else {
      guard record.pid == nil else { return ["workspace retained: process exit unproven"] }
      // Provisioners name a new lease for its dispatch; a predecessor keeps its own name.
      guard workspace.path.hasSuffix("/" + id.value) else {
        return ["inherited workspace retained after pre-spawn failure"]
      }
      try await workspaces.reclaim(workspace)
      return ["provisioned workspace rolled back before spawn"]
    }
    guard let policy = facts.teardown, policy.includes(ending.state) else { return [] }
    try policy.validate(provisioned: true)
    let capture = TeardownCapture(secrets: secrets)
    let notes = await hook(policy, workspace: workspace.path, capture: capture)
    try await capture.save(id, records: records)
    try await workspaces.reclaim(workspace)
    return notes + ["provisioned workspace reclaimed"]
  }

  private func hook(
    _ policy: TeardownPolicy,
    workspace: String,
    capture: TeardownCapture,
  ) async -> [String] {
    guard let executable = policy.command.first else { return ["teardown hook not started"] }
    do {
      let process = try await spawner.spawn(ProcessSpec(
        executable: executable,
        arguments: policy.command.dropFirst()
          .map { $0 == "{workspace}" ? workspace : $0
          },
        environment: [:],
        workingDirectory: "/",
      ))
      return await withTaskGroup(of: [String].self) { group in
        group.addTask {
          for await event in process.events {
            switch event {
            case let .exited(code): return ["teardown hook exit: \(code)"]
            case let .signalled(signal): return ["teardown hook signal: \(signal)"]
            case let .output(stream, bytes): await capture.consume(bytes, stream: stream)
            }
          }
          return ["teardown hook ended without exit evidence"]
        }
        group.addTask {
          do { try await Task.sleep(for: deadline) } catch { return [] }
          return ["teardown hook timed out"]
        }
        let notes = await group.next() ?? []
        group.cancelAll()
        if notes == ["teardown hook timed out"] {
          await process.stop(gracePeriod: .milliseconds(200))
        }
        return notes
      }
    } catch { return ["teardown hook not started: \(error)"] }
  }
}
