import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// The record first, so a refusal has somewhere to land and nothing is ever
/// left running on paper that is not running in fact.
@Suite("workers.launch.the-record-exists-before-the-process-starts", .timeLimit(.minutes(1)))
struct TheRecordExistsBeforeTheProcessStartsTests {
  // @use-case:workers.launch.the-record-exists-before-the-process-starts#unit-tests.the-output-ledger-is-owned-before-a-real-worker-can-emit-bytes
  @Test func `the output ledger is owned before a real worker can emit bytes`() async throws {
    let root = try TemporaryRoot()
    let stage = LaunchStage()
    let ledger = root.url.appending(path: "dispatches/\(stage.id.value)/output.json")
    // The worker looks for the ledger the moment it is spawned, as the first
    // thing a real one could do, then writes thirty bytes.
    let spawner = MockProgramSpawner { process in
      guard FileManager.default.fileExists(atPath: ledger.path) else { return .exited(42) }
      await process.say(Data("123456789012345678901234567890".utf8))
      return .exited(0)
    }
    let store = try FileOutputStore(root: root.url, ceilings: OutputCeilings(liveBytesTotal: 20))
    let launcher = Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .attached),
        clis: [
          "c": LaunchStage.minimalRow(),
        ],
      ),
      records: FileRecordStore(root: root.url),
      output: store,
      spawner: spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/cowork",
      files: MemoryLaunchFiles(),
      clock: ManualClock(),
    )
    let ending = try await launcher.launch(stage.request(), as: "c").settled()
    #expect(ending.state == .succeeded, "the ledger must exist at the instant spawn runs")
    let captured = try await store.read(.stdout, of: stage.id)
    #expect(captured.bytes.count == 20)
    #expect(captured.droppedBytes == 10)
  }

  // @use-case:end workers.launch.the-record-exists-before-the-process-starts#unit-tests.the-output-ledger-is-owned-before-a-real-worker-can-emit-bytes

  // @use-case:workers.launch.the-record-exists-before-the-process-starts#unit-tests.the-record-is-running-before-spawn-is-called
  @Test func `the record is running before spawn is called`() async throws {
    let stage = LaunchStage(script: .init(lingers: .seconds(5)))
    let handle = try await stage.launch()
    #expect(await stage.records.read(stage.id)?.state == .running)
    #expect(await stage.spawner.specs.count == 1)
    await handle.cancel()
  }

  // @use-case:end workers.launch.the-record-exists-before-the-process-starts#unit-tests.the-record-is-running-before-spawn-is-called

  // @use-case:workers.launch.the-record-exists-before-the-process-starts#unit-tests.a-refused-spawn-ends-the-record-as-failed-with-the-refusal-in-its-reason
  @Test func `a refused spawn ends the record as failed with the refusal in its reason`(
  ) async throws {
    let stage = LaunchStage(script: .init(refusal: .noSuchExecutable("/bin/c")))
    await #expect(throws: LaunchRefusal.spawn(.noSuchExecutable("/bin/c"))) {
      try await stage.launch()
    }
    let record = try #require(await stage.records.read(stage.id))
    #expect(record.state == .failed)
    #expect(record.ending?.reason == "spawn.no_such_executable")
    #expect(record.ending?.detail?.contains("/bin/c") == true)
  }

  // @use-case:end workers.launch.the-record-exists-before-the-process-starts#unit-tests.a-refused-spawn-ends-the-record-as-failed-with-the-refusal-in-its-reason

  // @use-case:workers.launch.the-record-exists-before-the-process-starts#unit-tests.a-refused-invocation-ends-the-record-as-failed-and-spawns-nothing
  @Test func `a refused invocation ends the record as failed and spawns nothing`() async throws {
    let stage = LaunchStage()
    await #expect(throws: LaunchRefusal.invocation(.rowTakesNoModel)) {
      try await stage.launch(stage.request(model: "opus"))
    }
    #expect(await stage.records.read(stage.id)?.state == .failed)
    #expect(await stage.spawner.specs.isEmpty)
  }

  // @use-case:end workers.launch.the-record-exists-before-the-process-starts#unit-tests.a-refused-invocation-ends-the-record-as-failed-and-spawns-nothing

  // @use-case:workers.launch.the-record-exists-before-the-process-starts#unit-tests.a-row-nobody-declared-is-refused-by-name-and-no-record-is-created
  @Test func `a row nobody declared is refused by name and no record is created`() async throws {
    let stage = LaunchStage()
    await #expect(throws: LaunchRefusal.noSuchRow("nope")) {
      try await stage.launcher.launch(stage.request(), as: "nope")
    }
    #expect(await stage.records.read(stage.id) == nil)
  }
  // @use-case:end workers.launch.the-record-exists-before-the-process-starts#unit-tests.a-row-nobody-declared-is-refused-by-name-and-no-record-is-created
}
