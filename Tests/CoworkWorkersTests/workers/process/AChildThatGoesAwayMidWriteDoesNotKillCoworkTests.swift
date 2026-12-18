import CoworkRecords
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A child that goes away mid-write must not take cowork with it. Measured:
/// stopping a lingering worker while a megabyte was still being fed to its
/// stdin killed the test process with SIGPIPE, nine runs in ten.
@Suite("workers.process.a-child-that-goes-away-mid-write-does-not-kill-cowork")
struct AChildThatGoesAwayMidWriteDoesNotKillCoworkTests {
  let spawner: any ProcessSpawning = ProcessSpawner()

  // @use-case:workers.process.a-child-that-goes-away-mid-write-does-not-kill-cowork#unit-tests.stopping-a-worker-while-stdin-is-still-being-written-does-not-kill-cowork
  @Test(arguments: Array(1 ... 5))
  func `stopping a worker while stdin is still being written does not kill cowork`(
    _: Int,
  ) async throws {
    let root = try TemporaryRoot()
    // A program that exits at once without reading stdin, so the write side
    // meets a closed pipe as fast as possible.
    let script = root.url.appendingPathComponent("exit-now")
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    let big = Data(repeating: UInt8(ascii: "x"), count: 8 << 20)
    let handle = try await spawner.spawn(ProcessSpec(
      executable: script.path, arguments: [], environment: ["PATH": "/usr/bin:/bin"], stdin: big,
    ))
    for await event in handle.events {
      if case .exited(0) = event {
        return
      }
    }
    Issue.record("the process did not report a clean exit")
  }

  // @use-case:end workers.process.a-child-that-goes-away-mid-write-does-not-kill-cowork#unit-tests.stopping-a-worker-while-stdin-is-still-being-written-does-not-kill-cowork

  // @use-case:workers.process.a-child-that-goes-away-mid-write-does-not-kill-cowork#unit-tests.stopping-a-lingering-worker-mid-write-settles-it-without-a-signal-reaching-cowork
  @Test func `stopping a lingering worker mid-write settles it without a signal reaching cowork`(
  ) async throws {
    let root = try TemporaryRoot()
    let harness = try FakeHarness(in: root, sleepSeconds: 30)
    let big = Data(repeating: UInt8(ascii: "x"), count: 8 << 20)
    let handle = try await spawner.spawn(ProcessSpec(
      executable: harness.executable,
      arguments: [],
      environment: ["PATH": "/usr/bin:/bin"],
      stdin: big,
    ))
    await handle.stop(gracePeriod: .milliseconds(100))
    var ending: ProcessEvent?
    for await event in handle.events {
      if case .output = event {
        continue
      }
      ending = event
    }
    #expect(ending != nil, "the stream ended with an ending event")
  }
  // @use-case:end workers.process.a-child-that-goes-away-mid-write-does-not-kill-cowork#unit-tests.stopping-a-lingering-worker-mid-write-settles-it-without-a-signal-reaching-cowork
}
