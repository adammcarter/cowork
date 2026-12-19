import CoworkRecords
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkWorkers

/// What settlement does when the leader exits on its own: whatever is left of
/// its group is killed, whether or not it still holds the output pipes. Run on
/// a made-up process table, in-process pipes and a clock the test turns; a
/// real worker's group is the end-to-end runner's to prove.
@Suite("workers.process.an-exit-ends-the-process-group", .timeLimit(.minutes(1)))
struct AnExitEndsTheProcessGroupTests {
  // @use-case:workers.process.an-exit-ends-the-process-group#unit-tests.natural-settlement-kills-surviving-group-members
  @Test(arguments: [
    false,
    true,
  ], [
    Int32(0),
    3,
  ])
  func `natural settlement kills surviving group members`(holdingPipes: Bool, status: Int32)
    async throws
  {
    let run = try PipedRun()
    defer { run.close() }
    let (leader, child) = run.group()
    await run.start()
    run.processes.exit(leader, code: status)
    if !holdingPipes {
      try run.closeOutput()
    }

    await run.drains.finish(with: .exited(status), group: leader)
    if holdingPipes {
      await run.clock.advance(by: .milliseconds(250), onceParked: 1)
    }
    await run.drains.settled()

    #expect(run.processes.wasDelivered(SIGKILL, to: -leader))
    #expect(!run.processes.isAlive(child), "settlement must not leave its descendant running")
    #expect(await run.collected().last == .exited(status))
  }

  // @use-case:end workers.process.an-exit-ends-the-process-group#unit-tests.natural-settlement-kills-surviving-group-members

  // @use-case:workers.process.an-exit-ends-the-process-group#unit-tests.a-stop-leaves-the-group-to-the-stop
  @Test func `a stopping run leaves the group to its stop`() async throws {
    let run = try PipedRun()
    defer { run.close() }
    let (leader, child) = run.group()
    await run.start()
    await run.drains.stopping()
    try run.closeOutput()

    await run.drains.finish(with: .signalled(SIGTERM), group: leader)
    await run.drains.settled()

    #expect(!run.processes.wasDelivered(SIGKILL, to: -leader))
    #expect(run.processes.isAlive(child), "the stop, not settlement, owns the group")
  }
  // @use-case:end workers.process.an-exit-ends-the-process-group#unit-tests.a-stop-leaves-the-group-to-the-stop
}

private extension PipedRun {
  /// A leader and a TERM-ignoring descendant in its group.
  func group() -> (leader: Int32, child: Int32) {
    let leader = processes.start()
    return (leader, processes.start(group: leader, ignoresTerm: true))
  }
}
