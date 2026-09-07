//: @use-case:workers.launch.a_worker_that_exits_before_reading_stdin_settles_cleanly
import CoworkConfig
import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A worker that exits at once while its stdin is still being fed settles as
/// it exited, and cowork is untouched. The SIGPIPE case, end to end.
@Suite("workers.launch.a_worker_that_exits_before_reading_stdin_settles_cleanly")
struct AWorkerThatExitsBeforeReadingStdinSettlesCleanlyTests {
  @Test func `a real program that exits without reading eight megabytes settles as succeeded`(
  ) async throws {
    let root = try TemporaryRoot()
    let script = root.url.appendingPathComponent("exit-now")
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    var row = LaunchStage.minimalRow()
    row.executable = script.path
    row.args = []
    row.taskDelivery = .stdinRaw
    let records = MemoryRecordStore()
    let output = MemoryOutputStore(records: records)
    let launcher = Launcher(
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
    var random = SeededGenerator(seed: 3)
    let id = DispatchID(minting: &random, at: 3)
    let big = String(repeating: "x", count: 8 << 20)
    let request = LaunchRequest(
      id: id,
      intent: "Big stdin",
      origin: Origin(session: "s"),
      invocation: InvocationRequest(task: big),
    )
    let ending = try await (launcher.launch(request, as: "c")).settled()
    #expect(ending.state == .succeeded)
    #expect(await output.read(.stdout, of: id).sealed)
  }
}

//: @use-case:end workers.launch.a_worker_that_exits_before_reading_stdin_settles_cleanly
