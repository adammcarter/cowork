import CoworkContract
import CoworkRecords
import Foundation

struct WorkspaceCleanup: WorkspaceCleaning {
  let records: any RecordStoring
  let workspaces: any WorkspaceReclaiming
  let spawner: any ProcessSpawning
  var secrets: Set<String> = []
  var deadline: Duration = .seconds(60)
  var clock: any Clock<Duration> = ContinuousClock()

  func clean(
    _ id: DispatchID,
    ending: Ending,
    processObserved: Bool,
    containment: Containment,
  ) async throws -> [String] {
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
    // A worker has run in this directory. `clean` is the absence of a known
    // fault under a same-UID survey, never proof of idleness — so anything
    // else holds the directory, and says which by name rather than leaving the
    // caller to find it on disk.
    if let hold = Self.hold(containment) {
      return ["workspace retained: \(hold)"]
    }
    try policy.validate(provisioned: true)
    let capture = TeardownCapture(secrets: secrets)
    let notes = await hook(policy, workspace: workspace.path, capture: capture)
    try await capture.save(id, records: records)
    try await workspaces.reclaim(workspace)
    return notes + ["provisioned workspace reclaimed"]
  }

  /// The name of the hold, or nil when teardown may proceed.
  private static func hold(_ containment: Containment) -> String? {
    switch containment {
    case .clean: nil
    case .fault: "containment_fault"
    case .survivors: "containment_survivors"
    // A live dispatch cannot reach teardown; both remaining cases mean the
    // same thing here — nobody looked.
    case .unchecked, .pending: "containment_unchecked"
    }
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
        group.addTask { [clock] in
          do { try await clock.sleep(for: deadline) } catch { return [] }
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
