import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A directory a worker has run in is not removed while anything of that worker
/// may still be alive in it — and the hold is named rather than left for the
/// caller to find on disk.
@Suite("workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so")
struct TeardownAfterARunWaitsForContainmentAndSaysSoTests {
  // @use-case:workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so#unit-tests.a-clean-survey-tears-down-as-declared
  @Test func `a clean survey tears down as declared`() async throws {
    let stage = LaunchChoicesStage()
    let record = try await stage.predecessor(tornDown: true)
    let spawner = MockSpawner()
    let notes = try await Self.clean(stage, spawner: spawner, record: record, containment: .clean)
    #expect(notes == ["teardown hook exit: 0", "provisioned workspace reclaimed"])
    #expect(await stage.workspaces.reclaimed.count == 1)
  }

  // @use-case:end workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so#unit-tests.a-clean-survey-tears-down-as-declared

  // @use-case:workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so#unit-tests.anything-but-clean-holds-the-directory-and-says-which
  @Test(arguments: [
    (Containment.fault, "workspace retained: containment_fault"),
    (Containment.survivors(1), "workspace retained: containment_survivors"),
    (Containment.unchecked, "workspace retained: containment_unchecked"),
  ])
  func `anything but clean holds the directory and says which`(
    containment: Containment,
    expected: String,
  ) async throws {
    let stage = LaunchChoicesStage()
    let record = try await stage.predecessor(tornDown: true)
    let spawner = MockSpawner()
    let notes = try await Self.clean(
      stage,
      spawner: spawner,
      record: record,
      containment: containment,
    )
    #expect(notes == [expected])
    #expect(await stage.workspaces.reclaimed.isEmpty, "cowork's own reclaim did not run either")
    #expect(await spawner.specs.isEmpty, "the caller's teardown command did not run")
  }

  // @use-case:end workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so#unit-tests.anything-but-clean-holds-the-directory-and-says-which

  // @use-case:workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so#unit-tests.the-hold-is-recorded-on-the-settled-record-and-changes-nothing-about-the-outcome
  @Test func `the hold is recorded on the settled record and changes nothing about the outcome`(
  ) async throws {
    let stage = LaunchChoicesStage(script: .init(containment: .survivors(2)))
    let handle = try await stage.launch(
      provision: true,
      teardown: TeardownPolicy(command: ["/bin/true", "{workspace}"]),
    )
    let ending = try await handle.settled()
    let record = try #require(await stage.records.read(handle.id))
    #expect(ending.state == .succeeded, "containment never rewrites the worker's outcome")
    #expect(record.completion?.notes.contains("workspace retained: containment_survivors") == true)
    #expect(record.completion?.containment == .survivors(2))
    #expect(await stage.workspaces.reclaimed.isEmpty)
    #expect(await stage.spawner.specs.count == 1, "only the worker was spawned")
  }

  // @use-case:end workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so#unit-tests.the-hold-is-recorded-on-the-settled-record-and-changes-nothing-about-the-outcome

  // @use-case:workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so#unit-tests.a-clean-run-through-the-launcher-still-tears-down
  @Test func `a clean run through the launcher still tears down`() async throws {
    let stage = LaunchChoicesStage()
    let handle = try await stage.launch(
      provision: true,
      teardown: TeardownPolicy(command: ["/bin/true", "{workspace}"]),
    )
    _ = try await handle.settled()
    #expect(await stage.workspaces.reclaimed.count == 1)
    #expect(await stage.records.read(handle.id)?.completion?.containment == .clean)
  }

  // @use-case:end workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so#unit-tests.a-clean-run-through-the-launcher-still-tears-down

  // @use-case:workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so#unit-tests.the-pre-spawn-rollback-is-not-held-by-containment
  @Test func `the pre-spawn rollback is not held by containment`() async throws {
    // No worker ever ran in this directory, so there is nothing to contain and
    // the unchecked verdict must not strand it.
    let stage = LaunchChoicesStage()
    let id = RecordStage.mint(seed: 1)
    var record = Record(
      id: id,
      backend: "c",
      intent: "Work",
      origin: Origin(session: "s"),
      startedAt: Date(),
      ending: Ending(state: .failed, at: Date(), reason: "spawn refused"),
    )
    let lease = WorkspaceLease(path: "/workspaces/" + id.value, device: 1, inode: 1)
    record.launchFacts = LaunchFacts(
      backendFingerprint: "f",
      workers: "detached",
      provisionedWorkspace: lease,
      teardown: TeardownPolicy(command: ["/bin/true"]),
    )
    try await stage.records.create(record)
    let cleanup = workspaceCleanup(
      records: stage.records,
      workspaces: stage.workspaces,
      spawner: MockSpawner(),
    )
    let notes = try await cleanup.clean(
      id,
      ending: #require(record.ending),
      processObserved: false,
      containment: .unchecked,
    )
    #expect(notes == ["provisioned workspace rolled back before spawn"])
    #expect(await stage.workspaces.reclaimed.count == 1)
  }
  // @use-case:end workers.workspace.teardown-after-a-run-waits-for-containment-and-says-so#unit-tests.the-pre-spawn-rollback-is-not-held-by-containment
}

private extension TeardownAfterARunWaitsForContainmentAndSaysSoTests {
  static func clean(
    _ stage: LaunchChoicesStage,
    spawner: MockSpawner,
    record: Record,
    containment: Containment,
  ) async throws -> [String] {
    let cleanup = workspaceCleanup(
      records: stage.records,
      workspaces: stage.workspaces,
      spawner: spawner,
    )
    return try await cleanup.clean(
      record.id,
      ending: #require(record.ending),
      processObserved: true,
      containment: containment,
    )
  }
}
