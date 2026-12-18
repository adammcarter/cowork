import CoworkRecords
import Darwin
import Testing
import TestSupport
@testable import CoworkWorkers

/// The stop a running worker gets: TERM to its whole group, a grace, then KILL
/// to whatever is left, run on a made-up process table and a clock the test
/// turns. That a real group really dies is the end-to-end runner's to prove
/// (scripts/tests/e2e/run.py cancel).
@Suite("workers.process.stopping-ends-the-process-group", .timeLimit(.minutes(1)))
struct StoppingEndsTheProcessGroupTests {
  // @use-case:workers.process.stopping-ends-the-process-group#unit-tests.stop-kills-descendants-even-after-their-leader-exits
  @Test(arguments: [
    false,
    true,
  ])
  func `stop kills descendants even after their leader exits`(leaderExits: Bool) async {
    let world = World()
    if leaderExits {
      world.processes.exit(world.leader, code: 0)
    }

    let stopping = Task {
      await world.stop.stop(group: world.leader, gracePeriod: .milliseconds(50))
    }
    await world.processes.delivered(SIGTERM, to: -world.leader)
    #expect(world.processes.isAlive(world.child), "the descendant ignores TERM")

    await world.clock.advance(by: .milliseconds(20), onceParked: 1)
    await world.clock.advance(by: .milliseconds(20), onceParked: 1)
    #expect(!world.processes.wasDelivered(SIGKILL, to: -world.leader), "still inside the grace")

    await world.clock.advance(by: .milliseconds(20), onceParked: 1)
    await stopping.value
    #expect(world.processes.wasDelivered(SIGKILL, to: -world.leader))
    #expect(!world.processes.isAlive(world.child), "the group is killed once the grace is out")
    #expect(!world.processes.isAlive(world.leader))
  }

  // @use-case:end workers.process.stopping-ends-the-process-group#unit-tests.stop-kills-descendants-even-after-their-leader-exits

  // @use-case:workers.process.stopping-ends-the-process-group#unit-tests.a-group-that-heeds-term-is-not-killed
  @Test func `a group that heeds TERM ends by it, and is never killed`() async {
    let world = World(childIgnoresTerm: false)

    await world.stop.stop(group: world.leader, gracePeriod: .seconds(30))

    #expect(!world.processes.isAlive(world.child))
    #expect(!world.processes.isAlive(world.leader))
    #expect(!world.processes.wasDelivered(SIGKILL, to: -world.leader))
    #expect(world.clock.sleeping == 0, "nothing waited out the grace")
  }
  // @use-case:end workers.process.stopping-ends-the-process-group#unit-tests.a-group-that-heeds-term-is-not-killed
}

private extension StoppingEndsTheProcessGroupTests {
  /// A leader and one descendant in its group.
  struct World {
    let processes = MockProcessTable()
    let clock = ManualClock()
    let leader: Int32
    let child: Int32

    init(childIgnoresTerm: Bool = true) {
      leader = processes.start()
      child = processes.start(group: leader, ignoresTerm: childIgnoresTerm)
    }

    var stop: GroupStop {
      GroupStop(signalling: processes, clock: clock, givesUpWhenCancelled: true)
    }
  }
}
