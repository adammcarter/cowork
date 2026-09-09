//: @use-case:workers.launch.a_worker_that_exits_before_reading_stdin_settles_cleanly
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// An exit code alone does not prove the worker ever held the task. A worker
/// that exits while eight megabytes of brief are still in cowork's hands is not
/// a success — and its broken pipe still reaches nothing but its own dispatch.
@Suite("workers.launch.a_worker_that_exits_before_reading_stdin_settles_cleanly")
struct AWorkerThatExitsBeforeReadingStdinSettlesCleanlyTests {
  @Test func `a task the worker never took ends failed, and cowork is untouched`() async throws {
    let stage = try Stage("exit 0\n")
    let ending = try await stage.launch(task: Self.oversized).settled()
    #expect(ending.state == .failed)
    #expect(ending.reason == "task_not_taken")
    #expect(await stage.output.read(.stdout, of: stage.id).sealed)
  }

  @Test func `a worker that read the whole task keeps its success`() async throws {
    let stage = try Stage("cat >/dev/null\nexit 0\n")
    let ending = try await stage.launch(task: Self.oversized).settled()
    #expect(ending.state == .succeeded)
    #expect(await stage.output.read(.stdout, of: stage.id).sealed)
  }

  @Test func `a sibling that read its own task whole is untouched by the one that did not`(
  ) async throws {
    let unread = try Stage("exit 0\n", seed: 4)
    let read = try Stage("cat >/dev/null\nexit 0\n", seed: 5)
    async let first = unread.launch(task: Self.oversized).settled()
    async let second = read.launch(task: Self.oversized).settled()
    #expect(try await first.state == .failed)
    #expect(try await second.state == .succeeded)
  }

  @Test(arguments: [
    // The KNOWN LIMIT, made visible: the pipe buffer takes a small brief while
    // the worker is alive, so the hand-over is complete and nothing here can
    // see whether the worker ever read it.
    (
      "a brief the pipe buffer swallows whole",
      "sleep 1\nexit 0\n",
      "small",
      TaskDelivery.stdinRaw,
      DispatchState.succeeded,
    ),
    (
      "a worker that failed on its own",
      "exit 3\n",
      Self.oversized,
      TaskDelivery.stdinRaw,
      DispatchState.failed,
    ),
    (
      "a run with no task bytes to deliver",
      "exit 0\n",
      "in argv",
      TaskDelivery.argv,
      DispatchState.succeeded,
    ),
  ])
  func `the rule judges only a would-be success whose bytes stayed behind`(
    _: String, script: String, task: String, delivery: TaskDelivery, state: DispatchState,
  ) async throws {
    let stage = try Stage(script, delivery: delivery)
    let ending = try await stage.launch(task: task).settled()
    #expect(ending.state == state)
    #expect(ending.reason != "task_not_taken")
  }
}

private extension AWorkerThatExitsBeforeReadingStdinSettlesCleanlyTests {
  /// Larger than any pipe buffer, so what the worker never read is visible.
  static let oversized = String(repeating: "x", count: 8 << 20)

  /// One real worker, fed its task on stdin, over the real spawner.
  struct Stage {
    let root: TemporaryRoot
    let records = MemoryRecordStore()
    let output: MemoryOutputStore
    let launcher: Launcher
    let id: DispatchID

    init(_ script: String, delivery: TaskDelivery = .stdinRaw, seed: UInt64 = 3) throws {
      root = try TemporaryRoot()
      let program = root.url.appending(path: "worker")
      try Data("#!/bin/sh\n\(script)".utf8).write(to: program)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o755], ofItemAtPath: program.path,
      )
      var row = LaunchStage.minimalRow()
      row.executable = program.path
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
        spawner: ProcessSpawner(),
        credentials: EnvironmentCredentials([:]),
        coworkExecutable: "/opt/cowork",
        files: MemoryLaunchFiles(),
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

//: @use-case:end workers.launch.a_worker_that_exits_before_reading_stdin_settles_cleanly
