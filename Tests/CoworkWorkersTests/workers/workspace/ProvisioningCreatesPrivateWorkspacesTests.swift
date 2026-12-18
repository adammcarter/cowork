import CoworkConfig
import CoworkDaemon
import CoworkFiles
import CoworkRecords
import CoworkRegistry
import CoworkTools
import CoworkTransport
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

@Suite("workers.workspace.provisioning-creates-private-workspaces", .timeLimit(.minutes(1)))
struct ProvisioningCreatesPrivateWorkspacesTests {
  // @use-case:workers.workspace.provisioning-creates-private-workspaces#unit-tests.placement-preserves-fallback-and-all-unrelated-invocation-fields
  @Test func `placement preserves fallback and all unrelated invocation fields`() throws {
    let original = InvocationRequest(
      task: "task",
      model: "model",
      effort: "low",
      workspace: "/old",
      resume: "handle",
      hasStandingText: true,
      fallbackWorkingDirectory: "/fallback",
      standingDirectory: "/records/standing/d",
    )
    let request = LaunchRequest(
      id: WaitStage.mint(seed: 10),
      intent: "place",
      origin: Origin(session: "s"),
      invocation: original,
    )
    let placed = request.placed(in: WorkspaceLease(path: "/new", device: 1, inode: 2))
    let before = try #require(JSONSerialization
      .jsonObject(with: JSONEncoder().encode(original)) as? [String: NSObject])
    var after = try #require(JSONSerialization
      .jsonObject(with: JSONEncoder().encode(placed.invocation)) as? [String: NSObject])
    after["workspace"] = before["workspace"]
    #expect(Set(before.keys) == Set(Mirror(reflecting: original).children.compactMap(\.label)))
    #expect(after == before)
  }

  // @use-case:end workers.workspace.provisioning-creates-private-workspaces#unit-tests.placement-preserves-fallback-and-all-unrelated-invocation-fields

  // @use-case:workers.workspace.provisioning-creates-private-workspaces#unit-tests.failed-successor-does-not-roll-back-inherited-workspace
  @Test func `failed successor does not roll back inherited workspace`() async throws {
    let stage = LaunchChoicesStage(script: .init(refusal: .failed("refused")))
    let lease = try await stage.workspaces.provision(for: WaitStage.mint(seed: 10))
    let request = LaunchRequest(
      id: WaitStage.mint(seed: 11),
      intent: "follow up",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(
        task: "Work",
        workspace: lease.path,
        resume: "handle",
      ),
      workspaceProvisioned: true,
      inheritedWorkspace: lease,
    )
    await #expect(throws: LaunchRefusal.self) { try await stage.launcher.launch(request, as: "c") }
    #expect(await stage.workspaces.reclaimed.isEmpty)
  }

  // @use-case:end workers.workspace.provisioning-creates-private-workspaces#unit-tests.failed-successor-does-not-roll-back-inherited-workspace

  // @use-case:workers.workspace.provisioning-creates-private-workspaces#unit-tests.private-directory-and-collision
  @Test func `private directory and collision`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let service = workspaceProvisioner(root: root)
    let id = WaitStage.mint(seed: 1)
    let lease = try await service.provision(for: id)
    let attrs = try FileManager.default.attributesOfItem(atPath: lease.path)
    #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    let fd = open(lease.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    defer { close(fd) }
    #expect(fd >= 0)
    #expect(try !FilePermissions.hasACL(fd))
    await #expect(throws: (any Error).self) { try await service.provision(for: id) }
    try await service.reclaim(lease)
    #expect(!FileManager.default.fileExists(atPath: lease.path))
  }

  // @use-case:end workers.workspace.provisioning-creates-private-workspaces#unit-tests.private-directory-and-collision

  // @use-case:workers.workspace.provisioning-creates-private-workspaces#unit-tests.provision-reaches-invocation
  @Test func `provision reaches invocation`() async throws {
    let stage = LaunchChoicesStage()
    let handle = try await stage.launch(provision: true)
    _ = try await handle.settled()
    let facts = try #require(await stage.records.read(handle.id)?.launchFacts)
    #expect(facts.workspace == "/workspaces/\(handle.id.value)")
    #expect(facts.provisionedWorkspace != nil)
    #expect(await stage.spawner.specs.first?.workingDirectory == facts.workspace)
    #expect(await stage.workspaces.reclaimed.isEmpty)
  }

  // @use-case:end workers.workspace.provisioning-creates-private-workspaces#unit-tests.provision-reaches-invocation

  // @use-case:workers.workspace.provisioning-creates-private-workspaces#unit-tests.concurrent-provisioning
  @Test(.soak) func `concurrent provisioning`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let service = workspaceProvisioner(root: root)
    try await withThrowingTaskGroup(of: String.self) { group in
      for seed in 1 ...
        50
      {
        group.addTask { try await service.provision(for: WaitStage.mint(seed: UInt64(seed))).path }
      }
      var paths: Set<String> = []
      for try await path in group {
        paths.insert(path)
      }
      #expect(paths.count == 50)
    }
  }

  // @use-case:end workers.workspace.provisioning-creates-private-workspaces#unit-tests.concurrent-provisioning

  // @use-case:workers.workspace.provisioning-creates-private-workspaces#unit-tests.pre-spawn-failure-rolls-back
  @Test func `pre spawn failure rolls back`() async throws {
    let stage = LaunchChoicesStage(script: .init(refusal: .failed("refused")))
    await #expect(throws: LaunchRefusal.self) { try await stage.launch(provision: true) }
    #expect(await stage.workspaces.created.count == 1)
    #expect(await stage.workspaces.reclaimed.count == 1)
  }

  // @use-case:end workers.workspace.provisioning-creates-private-workspaces#unit-tests.pre-spawn-failure-rolls-back

  // @use-case:workers.workspace.provisioning-creates-private-workspaces#unit-tests.symlink-root-refuses
  @Test func `symlink root refuses`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createSymbolicLink(atPath: root.path, withDestinationPath: "/tmp")
    let service = workspaceProvisioner(root: root)
    await #expect(throws: (any Error).self) {
      try await service.provision(for: WaitStage.mint(seed: 1))
    }
  }

  // @use-case:end workers.workspace.provisioning-creates-private-workspaces#unit-tests.symlink-root-refuses

  // @use-case:workers.workspace.provisioning-creates-private-workspaces#unit-tests.record-root-provides-the-default
  @Test func `record root provides the default`() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let records = FileRecordStore(root: root)
    let stage = LaunchChoicesStage()
    let launcher: any Launching = Launcher(
      configuration: stage.configuration,
      records: records,
      output: FileOutputStore(root: root),
      spawner: stage.spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/cowork",
      clock: ManualClock(),
    )
    let handle = try await launcher.launch(
      LaunchRequest(
        id: WaitStage.mint(seed: 1),
        intent: "Work",
        origin: Origin(session: "s"),
        invocation: InvocationRequest(task: "Work"),
        provisionWorkspace: true,
      ),
      as: "c",
    )
    _ = try await handle.settled()
    let facts = try #require(try await records.read(handle.id)?.launchFacts)
    #expect(facts.workspace == root.appending(path: "workspaces/\(handle.id.value)").path)
    #expect(try FileManager.default.fileExists(atPath: #require(facts.workspace)))
  }
  // @use-case:end workers.workspace.provisioning-creates-private-workspaces#unit-tests.record-root-provides-the-default
}
