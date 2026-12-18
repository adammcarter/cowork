import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// An exit code alone does not prove the worker ever held the task. A worker
/// that exits while more of its brief is still in cowork's hands than a pipe
/// could have held is not a success, and it reaches nothing but its own
/// dispatch.
///
/// The process here is a fake whose pipe is a model: what the launcher does
/// with the handle's answer is proven here, and the real pipe, its buffer and
/// the broken pipe a real worker leaves are proven by the real-process journeys
/// under scripts/tests.
@Suite(
  "workers.launch.a-worker-that-exits-before-reading-stdin-settles-cleanly",
  .timeLimit(.minutes(1)),
)
struct AWorkerThatExitsBeforeReadingStdinSettlesCleanlyTests {
  // @use-case:workers.launch.a-worker-that-exits-before-reading-stdin-settles-cleanly#unit-tests.a-task-the-worker-never-took-ends-failed-and-cowork-is-untouched
  @Test func `a task the worker never took ends failed, and cowork is untouched`() async throws {
    let stage = Stage(Self.exits(0))
    let ending = try await stage.launch(task: Self.oversized).settled()
    #expect(ending.state == .failed)
    #expect(ending.reason == "task_not_taken")
    #expect(await stage.output.read(.stdout, of: stage.id).sealed)
  }

  // @use-case:end workers.launch.a-worker-that-exits-before-reading-stdin-settles-cleanly#unit-tests.a-task-the-worker-never-took-ends-failed-and-cowork-is-untouched

  // @use-case:workers.launch.a-worker-that-exits-before-reading-stdin-settles-cleanly#unit-tests.a-worker-that-read-the-whole-task-keeps-its-success
  @Test func `a worker that read the whole task keeps its success`() async throws {
    let stage = Stage(Self.readsEverything)
    let ending = try await stage.launch(task: Self.oversized).settled()
    #expect(ending.state == .succeeded)
    #expect(await stage.output.read(.stdout, of: stage.id).sealed)
  }

  // @use-case:end workers.launch.a-worker-that-exits-before-reading-stdin-settles-cleanly#unit-tests.a-worker-that-read-the-whole-task-keeps-its-success

  // @use-case:workers.launch.a-worker-that-exits-before-reading-stdin-settles-cleanly#unit-tests.a-sibling-that-read-its-own-task-whole-is-untouched-by-the-one-that-did-not
  @Test func `a sibling that read its own task whole is untouched by the one that did not`(
  ) async throws {
    let unread = Stage(Self.exits(0), seed: 4)
    let read = Stage(Self.readsEverything, seed: 5)
    async let first = unread.launch(task: Self.oversized).settled()
    async let second = read.launch(task: Self.oversized).settled()
    #expect(try await first.state == .failed)
    #expect(try await second.state == .succeeded)
  }

  // @use-case:end workers.launch.a-worker-that-exits-before-reading-stdin-settles-cleanly#unit-tests.a-sibling-that-read-its-own-task-whole-is-untouched-by-the-one-that-did-not

  // @use-case:workers.launch.a-worker-that-exits-before-reading-stdin-settles-cleanly#unit-tests.the-rule-judges-only-a-would-be-success-whose-bytes-stayed-behind
  @Test(arguments: [
    // The KNOWN LIMIT, made visible: the pipe buffer takes a small brief while
    // the worker is alive, so the hand-over is complete and nothing here can
    // see whether the worker ever read it.
    (
      "a brief the pipe buffer swallows whole",
      Int32(0),
      "small",
      TaskDeliveryExpectation(delivery: .stdinRaw, state: .succeeded),
    ),
    (
      "a worker that failed on its own",
      3,
      Self.oversized,
      TaskDeliveryExpectation(delivery: .stdinRaw, state: .failed),
    ),
    (
      "a run with no task bytes to deliver",
      0,
      "in argv",
      TaskDeliveryExpectation(delivery: .argv, state: .succeeded),
    ),
  ])
  func `the rule judges only a would-be success whose bytes stayed behind`(
    _: String,
    status: Int32,
    task: String,
    expectation: TaskDeliveryExpectation,
  ) async throws {
    let stage = Stage(Self.exits(status), delivery: expectation.delivery)
    let ending = try await stage.launch(task: task).settled()
    #expect(ending.state == expectation.state)
    #expect(ending.reason != "task_not_taken")
  }
  // @use-case:end workers.launch.a-worker-that-exits-before-reading-stdin-settles-cleanly#unit-tests.the-rule-judges-only-a-would-be-success-whose-bytes-stayed-behind
}

private extension AWorkerThatExitsBeforeReadingStdinSettlesCleanlyTests {
  /// How much stdin the modelled pipe takes unread.
  static let pipeCapacity = 4096
  /// Larger than the modelled pipe, so what the worker never read is visible.
  static let oversized = String(repeating: "x", count: 4 * pipeCapacity)

  /// A worker that ends with `status` without reading a byte.
  static func exits(_ status: Int32) -> MockProgramHandle.Program {
    { _ in .exited(status) }
  }

  /// A worker that reads its stdin to the end, then succeeds.
  static var readsEverything: MockProgramHandle.Program {
    { process in
      _ = await process.readToEnd()
      return .exited(0)
    }
  }

  /// One worker, fed its task on stdin.
  struct Stage {
    let records = MemoryRecordStore()
    let output: MemoryOutputStore
    let launcher: Launcher
    let id: DispatchID

    init(
      _ program: @escaping MockProgramHandle.Program,
      delivery: TaskDelivery = .stdinRaw,
      seed: UInt64 = 3,
    ) {
      var row = LaunchStage.minimalRow()
      row.args = delivery == .argv ? ["{task}"] : []
      row.taskDelivery = delivery
      output = MemoryOutputStore(records: records)
      var random = SeededGenerator(seed: seed)
      id = DispatchID(minting: &random, at: seed)
      launcher = Launcher(
        configuration: Configuration(
          schemaVersion: 1,
          general: General(attachment: .attached),
          clis: ["c": row],
        ),
        records: records,
        output: output,
        spawner: MockProgramSpawner(
          pipeCapacity: AWorkerThatExitsBeforeReadingStdinSettlesCleanlyTests.pipeCapacity,
          fallback: program,
        ),
        credentials: EnvironmentCredentials([:]),
        coworkExecutable: "/opt/cowork",
        files: MemoryLaunchFiles(),
        clock: ManualClock(),
      )
    }

    func launch(task: String) async throws -> any LaunchHandle {
      try await launcher.launch(
        LaunchRequest(
          id: id,
          intent: "Big stdin",
          origin: Origin(session: "s"),
          invocation: InvocationRequest(task: task),
        ),
        as: "c",
      )
    }
  }
}
