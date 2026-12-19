import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// A child that goes away mid-write must not take cowork with it. Measured on
/// the real spawner: stopping a lingering worker while a megabyte was still
/// being fed to its stdin killed the test process with SIGPIPE, nine runs in
/// ten. Here the test is the child, and closes its end of stdin under the
/// writer; a SIGPIPE would end this test process the same way.
@Suite(
  "workers.process.a-child-that-goes-away-mid-write-does-not-kill-cowork",
  .timeLimit(.minutes(1)),
)
struct AChildThatGoesAwayMidWriteDoesNotKillCoworkTests {
  // @use-case:workers.process.a-child-that-goes-away-mid-write-does-not-kill-cowork#unit-tests.stopping-a-worker-while-stdin-is-still-being-written-does-not-kill-cowork
  @Test func `a child that exits without reading stdin does not kill cowork`() async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start(stdin: Data(repeating: UInt8(ascii: "x"), count: 8 << 20))

    // The child exits at once, never reading: its end of stdin closes.
    try run.stdin.fileHandleForReading.close()
    try run.closeOutput()
    await run.drains.finish(with: .exited(0), group: 0)

    let events = await run.collected()
    #expect(events.last == .exited(0))
    #expect(
      await !run.input.taskWasTaken(),
      "the task did not reach the child, and the run says so",
    )
  }

  // @use-case:end workers.process.a-child-that-goes-away-mid-write-does-not-kill-cowork#unit-tests.stopping-a-worker-while-stdin-is-still-being-written-does-not-kill-cowork

  // @use-case:workers.process.a-child-that-goes-away-mid-write-does-not-kill-cowork#unit-tests.stopping-a-lingering-worker-mid-write-settles-it-without-a-signal-reaching-cowork
  @Test func `stopping a lingering worker mid-write settles it without a signal reaching cowork`(
  ) async throws {
    let run = try PipedRun()
    defer { run.close() }
    await run.start(stdin: Data(repeating: UInt8(ascii: "x"), count: 8 << 20))

    // The stop a running process makes, while its writer waits on a full pipe.
    await run.drains.stopping()
    await run.input.close()
    try run.stdin.fileHandleForReading.close()
    try run.closeOutput()
    await run.drains.finish(with: .signalled(SIGTERM), group: 0)
    await run.drains.settled()

    let events = await run.collected()
    #expect(events.last == .signalled(SIGTERM), "the stream ended with an ending event")
  }
  // @use-case:end workers.process.a-child-that-goes-away-mid-write-does-not-kill-cowork#unit-tests.stopping-a-lingering-worker-mid-write-settles-it-without-a-signal-reaching-cowork
}
