import CoworkConfig
import CoworkContract
import CoworkRecords
import CoworkWorkers
import Foundation
import Testing
import TestSupport

@Suite("workers.isolation.isolated-home-is-private-and-removed", .timeLimit(.minutes(1)))
struct IsolatedHomeIsPrivateAndRemovedTests {
  // @use-case:workers.isolation.isolated-home-is-private-and-removed#unit-tests.cleanup-waits-for-another-live-home-claimant
  @Test func `cleanup waits for another live home claimant`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let configuration = MockScriptedConfiguration.oneRow(LaunchStage.minimalRow())
    let first = LaunchStage().request()
    let next = LaunchRequest(
      id: RecordStage.mint(seed: 2),
      intent: "successor",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "next"),
    )
    for request in [
      first,
      next,
    ] {
      try await records.create(request.admittedRecord(backend: "c", configuration: configuration))
    }
    let homes = isolatedHomes(root: root.url)
    _ = try await homes.prepare(Isolation(variable: "TEST_HOME", seed: ""), for: first.id)
    let home = try #require(await homes.lease(for: first.id))
    for id in [
      first.id,
      next.id,
    ] {
      try await records.recordIsolatedHome(home, for: id)
    }
    let files = LaunchFileWriter(records: records)
    try await records.end(first.id, with: Ending(state: .succeeded, at: Date(), exitStatus: 0))
    _ = try await files.removeAll(for: first.id)
    #expect(home.isPresent)
    try await records.complete(first.id, with: Completion(at: Date(), processObserved: true))
    try await records.end(next.id, with: Ending(state: .succeeded, at: Date(), exitStatus: 0))
    _ = try await files.removeAll(for: next.id)
    #expect(!home.isPresent)
  }

  // @use-case:end workers.isolation.isolated-home-is-private-and-removed#unit-tests.cleanup-waits-for-another-live-home-claimant

  // @use-case:workers.isolation.isolated-home-is-private-and-removed#unit-tests.failed-unspawned-successor-preserves-retained-predecessor-home
  @Test func `failed unspawned successor preserves retained predecessor home`() async throws {
    let root = try TemporaryRoot()
    let records = FileRecordStore(root: root.url)
    let configuration = MockScriptedConfiguration.oneRow(LaunchStage.minimalRow())
    let first = LaunchStage().request()
    let next = LaunchRequest(
      id: RecordStage.mint(seed: 20),
      intent: "successor",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: "next"),
    )
    try await records.create(first.admittedRecord(backend: "c", configuration: configuration))
    let homes = isolatedHomes(root: root.url)
    _ = try await homes.prepare(Isolation(variable: "TEST_HOME", seed: ""), for: first.id)
    let home = try #require(await homes.lease(for: first.id))
    try await records.recordIsolatedHome(home, for: first.id)
    try await records.continueWith("retained", for: first.id)
    try await records.end(first.id, with: Ending(state: .succeeded, at: Date()))
    try await records.complete(first.id, with: Completion(at: Date(), processObserved: true))
    try await records.create(next.admittedRecord(backend: "c", configuration: configuration))
    try await records.recordIsolatedHome(home, for: next.id)
    try await records.end(next.id, with: Ending(state: .failed, at: Date()))
    _ = try await LaunchFileWriter(records: records).removeAll(for: next.id)
    #expect(home.isPresent)
  }

  // @use-case:end workers.isolation.isolated-home-is-private-and-removed#unit-tests.failed-unspawned-successor-preserves-retained-predecessor-home

  // @use-case:workers.isolation.isolated-home-is-private-and-removed#unit-tests.creates-and-cleans
  @Test func `creates and cleans`() async throws {
    let root = try TemporaryRoot()
    let seed = root.url.appending(path: "auth.json")
    try Data("private seed".utf8).write(to: seed)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: seed.path)
    var row = LaunchStage.minimalRow()
    row.isolation = Isolation(variable: "TEST_HOME", seed: seed.path)
    let records = FileRecordStore(root: root.url)
    let output = FileOutputStore(root: root.url)
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
    let launcher = Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: output,
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/unused",
      clock: ManualClock(),
    )
    let stage = LaunchStage()
    let handle = try await launcher.launch(stage.request(), as: "c")
    let path = await spawner.specs.first?.environment["TEST_HOME"]
    #expect(path != nil)
    if let path {
      #expect(path.hasPrefix(root.url.appending(path: "dispatches/\(stage.id.value)/").path))
      #expect(try String(contentsOfFile: path + "/auth.json", encoding: .utf8) == "private seed")
      #expect(try !FileACL.hasEntries(path))
      #expect(try !FileACL.hasEntries(path + "/auth.json"))
      let attrs = try FileManager.default.attributesOfItem(atPath: path)
      #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o700)
      try Data("changed".utf8).write(to: URL(filePath: path + "/auth.json"))
      #expect(try String(contentsOf: seed, encoding: .utf8) == "private seed")
    }
    await handle.cancel()
    if let path {
      #expect(!FileManager.default.fileExists(atPath: path))
    }
  }

  // @use-case:end workers.isolation.isolated-home-is-private-and-removed#unit-tests.creates-and-cleans

  // @use-case:workers.isolation.isolated-home-is-private-and-removed#unit-tests.spawn-failure-still-cleans-the-home
  @Test func `spawn failure still cleans the home`() async throws {
    var row = LaunchStage.minimalRow()
    row.session = Session(protocolName: .streamJSON, args: [])
    row.isolation = Isolation(variable: "TEST_HOME", seed: "")
    let homes = MemoryIsolatedHomes()
    let spawner = MockSpawner(fallback: .init(refusal: .failed("refused")))
    let rig = SessionDriverRig(row: row, spawner: spawner, homes: homes)
    do {
      _ = try await rig.launch()
      Issue.record("spawn unexpectedly succeeded")
    } catch {}
    #expect(await homes.prepared == [rig.id])
    #expect(await homes.removed == [rig.id])
    #expect(await rig.records.read(rig.id)?.completion != nil)
  }

  // @use-case:end workers.isolation.isolated-home-is-private-and-removed#unit-tests.spawn-failure-still-cleans-the-home

  // @use-case:workers.isolation.isolated-home-is-private-and-removed#unit-tests.independent-homes
  @Test(.soak) func `independent homes`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 30 {
        group.addTask { try await `creates and cleans`() }
      }
      try await group.waitForAll()
    }
  }

  // @use-case:end workers.isolation.isolated-home-is-private-and-removed#unit-tests.independent-homes

  // @use-case:workers.isolation.isolated-home-is-private-and-removed#unit-tests.successor-cleanup-removes-the-private-home
  @Test func `successor cleanup removes the private home`() async throws {
    let root = try TemporaryRoot()
    var row = LaunchStage.minimalRow()
    row.isolation = Isolation(variable: "TEST_HOME", seed: "")
    let records = FileRecordStore(root: root.url)
    let spawner = MockSpawner(fallback: .init(lingers: .seconds(60)))
    let launcher = Launcher(
      configuration: MockScriptedConfiguration.oneRow(row),
      records: records,
      output: FileOutputStore(root: root.url),
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/unused",
      clock: ManualClock(),
    )
    let stage = LaunchStage()
    let handle = try await launcher.launch(stage.request(), as: "c")
    let home = try #require(await spawner.specs.first?.environment["TEST_HOME"])
    #expect(FileManager.default.fileExists(atPath: home))
    let successor = LaunchFileWriter(records: records)
    _ = try await successor.removeAll(for: stage.id)
    #expect(!FileManager.default.fileExists(atPath: home))
    await handle.cancel()
  }
  // @use-case:end workers.isolation.isolated-home-is-private-and-removed#unit-tests.successor-cleanup-removes-the-private-home
}
