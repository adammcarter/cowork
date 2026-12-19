import CoworkConfig
import CoworkContract
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// Exit 0 settles as succeeded, non-zero as failed with the status; output is
/// sealed after the ending is written, never before.
@Suite(
  "workers.launch.an-exit-settles-the-record-and-seals-the-output-in-that-order",
  .timeLimit(.minutes(1)),
)
struct AnExitSettlesTheRecordAndSealsTheOutputInThatOrderTests {
  // @use-case:workers.launch.an-exit-settles-the-record-and-seals-the-output-in-that-order#unit-tests.stopping-joins-queued-appends-before-sealing
  @Test(arguments: [
    false,
    true,
  ])
  func `stopping joins queued appends before sealing`(timeout: Bool) async throws {
    let store = MockHeldStorage()
    let id = RecordStage.mint()
    try await store.create(RecordStage.record(id))
    await store.hold("append")
    let process = try await MockSpawner(fallback: .init(
      stdout: Data("out".utf8), stderr: Data("err".utf8), lingers: .seconds(60),
    )).spawn(ProcessSpec(executable: "/bin/fake", arguments: [], environment: [:]))
    let clock = ManualClock()
    let run = Run(
      id: id,
      handle: process,
      settler: Settler(
        id: id,
        records: store,
        output: store,
        files: MemoryLaunchFiles(),
      ),
      output: store,
    )
    await run.follow(timeout: timeout ? .seconds(5) : nil, clock: clock)
    try #require(await store.until { $0.isHolding })
    let stopping = Task {
      if timeout {
        await clock.advance(by: .seconds(5), onceParked: 1)
      } else {
        await run.cancel()
      }
    }
    // The worker has been stopped and said so while its first append is still
    // held. Sealing now would refuse the held append and the queued stderr,
    // so the bytes below are the proof that the seal waited for both.
    let worker = try #require(process as? MockHandle)
    await worker.whenEnded()
    #expect(await store.sealCalls == 0, "the held append and queued stderr must precede seal")
    await store.release()
    await stopping.value
    _ = try await run.settled()
    #expect(await store.output.read(.stdout, of: id).bytes == Data("out".utf8))
    #expect(await store.output.read(.stderr, of: id).bytes == Data("err".utf8))
    #expect(await store.sealCalls == 1)
  }

  // @use-case:end workers.launch.an-exit-settles-the-record-and-seals-the-output-in-that-order#unit-tests.stopping-joins-queued-appends-before-sealing

  // @use-case:workers.launch.an-exit-settles-the-record-and-seals-the-output-in-that-order#unit-tests.an-exit-status-becomes-the-ending
  @Test(arguments: [
    (
      Int32(0),
      DispatchState.succeeded,
    ),
    (
      3,
      .failed,
    ),
    (
      127,
      .failed,
    ),
  ])
  func `an exit status becomes the ending`(status: Int32, state: DispatchState) async throws {
    let stage = LaunchStage(script: .init(ending: .exited(status)))
    let ending = try await (stage.launch()).settled()
    #expect(ending.state == state)
    #expect(ending.exitStatus == status)
    #expect(await stage.records.read(stage.id)?.ending == ending)
    #expect(await stage.output.read(.stdout, of: stage.id).sealed)
  }

  // @use-case:end workers.launch.an-exit-settles-the-record-and-seals-the-output-in-that-order#unit-tests.an-exit-status-becomes-the-ending

  // @use-case:workers.launch.an-exit-settles-the-record-and-seals-the-output-in-that-order#unit-tests.the-ending-is-written-before-the-output-is-sealed
  @Test func `the ending is written before the output is sealed`() async throws {
    let stage = LaunchStage(script: .init(stdout: Data("x".utf8)))
    let observer = MockOrderedStorage(records: stage.records, output: stage.output, id: stage.id)
    let launcher = Launcher(
      configuration: Configuration(
        schemaVersion: 1,
        general: General(attachment: .attached),
        clis: ["c": LaunchStage.minimalRow()],
      ),
      records: observer,
      output: observer,
      spawner: stage.spawner,
      credentials: EnvironmentCredentials([:]),
      coworkExecutable: "/opt/cowork",
      files: stage.files,
      clock: ManualClock(),
    )
    _ = try await (launcher.launch(stage.request(), as: "c")).settled()
    #expect(await observer.order == ["end", "seal"])
  }
  // @use-case:end workers.launch.an-exit-settles-the-record-and-seals-the-output-in-that-order#unit-tests.the-ending-is-written-before-the-output-is-sealed
}
