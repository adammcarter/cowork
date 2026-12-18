import CoworkConfig
import CoworkDaemon
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport

@Suite("workers.workspace.completion-obeys-teardown-policy", .timeLimit(.minutes(1)))
struct CompletionObeysTeardownPolicyTests {
  // @use-case:workers.workspace.completion-obeys-teardown-policy#unit-tests.cleanup-precedes-completion
  @Test func `cleanup precedes completion`() async throws {
    let stage = LaunchChoicesStage()
    let handle = try await stage.launch(
      provision: true,
      teardown: TeardownPolicy(command: ["/bin/true", "{workspace}"]),
    )
    _ = try await handle.settled()
    #expect(await stage.workspaces.reclaimed.count == 1)
    #expect(await stage.spawner.specs.count == 2)
    #expect(await stage.spawner.specs.last?.arguments == ["/workspaces/\(handle.id.value)"])
    #expect(await stage.spawner.specs.last?.workingDirectory == "/")
    #expect(await stage.records.read(handle.id)?.completion != nil)
  }

  // @use-case:end workers.workspace.completion-obeys-teardown-policy#unit-tests.cleanup-precedes-completion

  // @use-case:workers.workspace.completion-obeys-teardown-policy#unit-tests.failed-hook-still-reclaims
  @Test func `failed hook still reclaims`() async throws {
    let stage = LaunchChoicesStage(script: .init(ending: .exited(7)))
    let handle = try await stage.launch(
      provision: true,
      teardown: TeardownPolicy(command: ["/bin/false"], on: ["succeeded", "failed"]),
    )
    _ = try await handle.settled()
    #expect(await stage.workspaces.reclaimed.count == 1)
    #expect(await stage.records.read(handle.id)?.completion?.notes
      .contains(where: { $0.contains("7") }) == true)
  }

  // @use-case:end workers.workspace.completion-obeys-teardown-policy#unit-tests.failed-hook-still-reclaims

  // @use-case:workers.workspace.completion-obeys-teardown-policy#unit-tests.unselected-ending-retains
  @Test func `unselected ending retains`() async throws {
    let stage = LaunchChoicesStage(script: .init(ending: .exited(7)))
    let handle = try await stage.launch(
      provision: true,
      teardown: TeardownPolicy(command: ["/bin/true"]),
    )
    _ = try await handle.settled()
    #expect(await stage.workspaces.reclaimed.isEmpty)
    #expect(await stage.spawner.specs.count == 1)
  }

  // @use-case:end workers.workspace.completion-obeys-teardown-policy#unit-tests.unselected-ending-retains

  // @use-case:workers.workspace.completion-obeys-teardown-policy#unit-tests.replacements-survive
  @Test func `replacements survive`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let service = workspaceProvisioner(root: root)
    let lease = try await service.provision(for: WaitStage.mint(seed: 1))
    try FileManager.default.moveItem(atPath: lease.path, toPath: lease.path + "-held")
    try FileManager.default.createDirectory(atPath: lease.path, withIntermediateDirectories: false)
    await #expect(throws: (any Error).self) { try await service.reclaim(lease) }
    #expect(FileManager.default.fileExists(atPath: lease.path))
  }

  // @use-case:end workers.workspace.completion-obeys-teardown-policy#unit-tests.replacements-survive

  // @use-case:workers.workspace.completion-obeys-teardown-policy#unit-tests.timed-out-hook-still-reclaims
  @Test func `timed out hook still reclaims`() async throws {
    let stage = LaunchChoicesStage()
    let record = try await stage.predecessor(tornDown: true)
    let clock = ManualClock()
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(120)), clock: clock)
    let cleanup = workspaceCleanup(
      records: stage.records,
      workspaces: stage.workspaces,
      spawner: spawner,
      deadline: .seconds(60),
      clock: clock,
    )
    let ending = try #require(record.ending)

    async let cleaned = cleanup.clean(
      record.id,
      ending: ending,
      processObserved: true,
      containment: .clean,
    )
    // The hook's own linger and the deadline are the two sleepers.
    await clock.advance(by: .seconds(60), onceParked: 2)
    let notes = try await cleaned

    #expect(notes.contains("teardown hook timed out"))
    #expect(await stage.workspaces.reclaimed.count == 1)
  }

  // @use-case:end workers.workspace.completion-obeys-teardown-policy#unit-tests.timed-out-hook-still-reclaims

  // @use-case:workers.workspace.completion-obeys-teardown-policy#unit-tests.cleanup-failure-does-not-complete
  @Test func `cleanup failure does not complete`() async throws {
    let stage = LaunchChoicesStage()
    await stage.workspaces.refuseReclaim()
    let handle = try await stage.launch(
      provision: true,
      teardown: TeardownPolicy(command: ["/bin/true"]),
    )
    await #expect(throws: SettlementFault.self) { try await handle.settled() }
    let record = try #require(await stage.records.read(handle.id))
    #expect(record.completion == nil)
    #expect(record.settlementFault != nil)
  }

  // @use-case:end workers.workspace.completion-obeys-teardown-policy#unit-tests.cleanup-failure-does-not-complete

  // @use-case:workers.workspace.completion-obeys-teardown-policy#unit-tests.real-process-uses-workspace-and-runs-hook
  @Test func `the worker is started in the workspace and the hook runs after it`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let marker = root.appending(path: "hook-ran")
    let records = FileRecordStore(root: root)
    let output = FileOutputStore(root: root)
    let spawner = MockSpawner()
    let row = CLI(
      executable: "/bin/pwd",
      args: [],
      taskDelivery: .argv,
      output: .raw,
      verdict: .exitCode,
    )
    let launcher: any Launching = Launcher(
      configuration: LaunchChoicesStage(row: row).configuration,
      records: records,
      output: output,
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/cowork",
      clock: ManualClock(),
    )
    let id = WaitStage.mint(seed: 1)
    let handle = try await launcher.launch(LaunchRequest(
      id: id,
      intent: "Work",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "Work"),
      teardown: TeardownPolicy(command: ["/usr/bin/touch", marker.path]),
      provisionWorkspace: true,
    ), as: "c")
    #expect(try await handle.settled().state == .succeeded)
    let record = try #require(try await records.read(id))
    let workspace = try #require(record.launchFacts?.workspace)
    let specs = await spawner.specs
    try #require(specs.count == 2, "the worker, then the hook")
    #expect(specs[0].workingDirectory == workspace)
    #expect(workspace.contains(id.value))
    #expect(specs[1].executable == "/usr/bin/touch")
    #expect(specs[1].arguments == [marker.path])
    #expect(!FileManager.default.fileExists(atPath: workspace))
    #expect(record.completion != nil)
  }

  // @use-case:end workers.workspace.completion-obeys-teardown-policy#unit-tests.real-process-uses-workspace-and-runs-hook

  // @use-case:workers.workspace.completion-obeys-teardown-policy#unit-tests.recovery-reclaims-the-recorded-location
  @Test func `recovery reclaims the recorded location`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let service = workspaceProvisioner(root: root)
    let id = WaitStage.mint(seed: 1)
    let lease = try await service.provision(for: id)
    let records = MemoryRecordStore()
    let output = MemoryOutputStore(records: records)
    var record = Record(
      id: id,
      backend: "c",
      intent: "Work",
      origin: Origin(session: "s"),
      startedAt: Date(),
      ending: Ending(state: .succeeded, at: Date()),
      launchFiles: [],
    )
    record.launchFacts = LaunchFacts(
      workspace: lease.path,
      backendFingerprint: "recorded",
      workers: "attached",
      provisionedWorkspace: lease,
      teardown: TeardownPolicy(command: ["/bin/true"]),
    )
    try await records.create(record)
    let spawner = MockSpawner()
    let settlement = Settlements.recording(
      id,
      records: records,
      output: output,
      spawner: spawner,
    )
    // A recovered dispatch tears down only once containment is clean; the
    // unchecked and faulted holds are the containment row's own business.
    try await settlement.settle(#require(record.ending), containment: .clean)
    _ = try await settlement.settled()
    #expect(!FileManager.default.fileExists(atPath: lease.path))
    #expect(await records.read(id)?.completion != nil)
    #expect(await spawner.specs.map(\.executable) == ["/bin/true"], "the recorded hook ran")
  }
  // @use-case:end workers.workspace.completion-obeys-teardown-policy#unit-tests.recovery-reclaims-the-recorded-location
}
