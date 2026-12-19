import CoworkRecords
import CoworkWorkers
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.inheritance.adopted-workers-are-observed-and-stopped", .timeLimit(.minutes(1)))
struct AdoptedWorkersAreObservedAndStoppedTests {
  // @use-case:daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.session-cancellation-escalates-to-the-inherited-process-group
  @Test func `session cancellation escalates to the inherited process group`() async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    let (leader, child) = try await inheritAGroupIgnoringTerm(stage, processes: processes)
    let successor = DaemonRig(stage: stage, processes: processes)
    let (running, _) = successor.start()
    let session = await successor.attach()
    await session.greeted()
    #expect(await successor.daemon.attachments.holding(DaemonStage.id(1))?.handle != nil)

    await session.ask(.cancel(DaemonStage.id(1)))

    // The leader ignores TERM; the grace before KILL runs on the rig's dial,
    // which the retirement watch shares, so it is turned until the KILL lands.
    await processes.delivered(SIGTERM, to: leader)
    try #require(await ticking(stage.clock, by: .seconds(1)) {
      await processes.delivered(SIGKILL, to: -leader)
      return !Task.isCancelled
    })
    #expect(!processes.isAlive(leader))
    #expect(!processes.isAlive(child), "the group goes, not only its leader")
    try #require(await stage.completed(1))
    #expect(try await stage.records.read(DaemonStage.id(1))?.ending?.state == .cancelled)
    #expect(await ticking(stage.clock, by: .seconds(1)) {
      await successor.held.until { await successor.daemon.attachments.liveCount == 0 }
    })
    await successor.stop(running)
    await session.hangUp()
  }

  // @use-case:end daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.session-cancellation-escalates-to-the-inherited-process-group

  // @use-case:daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.the-grace-before-kill-is-the-launchs-own-clock
  @Test func `the grace before kill is the launch's own clock`() async throws {
    let stage = try DaemonStage()
    let clock = ManualClock()
    let processes = MockProcessTable()
    let leader = processes.start(ignoresTerm: true)
    let child = processes.start(group: leader, ignoresTerm: true)
    var record = stage.leftRunning(1)
    record.pid = leader
    record.processStartTime = processes.birth(of: leader)
    record.launchFiles = []
    try await stage.records.create(record)
    let handle = AdoptedLaunch(
      record: record,
      pid: leader,
      records: stage.records,
      output: stage.output,
      observing: processes,
      identifying: processes,
      signalling: processes,
      clock: clock,
      wall: clock,
    )

    let cancelling = Task { await handle.cancel() }
    await processes.delivered(SIGTERM, to: leader)
    await clock.parked(atLeast: 1)
    clock.advance(by: .milliseconds(1999))

    #expect(clock.sleeping == 1, "the grace is not over a millisecond early")
    #expect(!processes.wasDelivered(SIGKILL, to: leader))

    clock.advance(by: .milliseconds(1))
    await processes.delivered(SIGKILL, to: -leader)
    await cancelling.value

    #expect(processes.wasDelivered(SIGKILL, to: leader))
    #expect(!processes.isAlive(leader))
    #expect(!processes.isAlive(child))
    #expect(try await stage.records.read(record.id)?.ending?.state == .cancelled)
  }

  // @use-case:end daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.the-grace-before-kill-is-the-launchs-own-clock

  // @use-case:daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.a-worker-gone-before-its-exit-is-handed-over-is-still-observed
  @Test func `a worker gone before its exit is handed over is still observed`() async throws {
    let stage = try DaemonStage()
    let clock = ManualClock()
    let processes = MockProcessTable()
    let pid = processes.start()
    var record = stage.leftRunning(1)
    record.pid = pid
    record.processStartTime = processes.birth(of: pid)
    record.launchFiles = []
    try await stage.records.create(record)
    let observer = MockHeldExitObserver(processes)
    let handle = AdoptedLaunch(
      record: record,
      pid: pid,
      records: stage.records,
      output: stage.output,
      observing: observer,
      identifying: processes,
      signalling: processes,
      clock: clock,
      wall: clock,
    )

    let cancelling = Task { await handle.cancel() }
    // TERM ends it and the exit is seen, but the launch is not told yet: the
    // grace runs out first, as it can on a loaded machine.
    await observer.seen()
    await clock.parked(atLeast: 1)
    clock.advance(by: .seconds(2))
    await Self
      .firstOf { await processes.delivered(SIGKILL, to: -pid) } or: { await observer.handed() }
    observer.release()
    await cancelling.value
    _ = try await handle.settled()

    let ended = try #require(try await stage.records.read(record.id))
    #expect(ended.ending?.state == .cancelled)
    #expect(ended.completion?.processObserved == true, "a pid that is gone is not a stranger")
  }

  // @use-case:end daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.a-worker-gone-before-its-exit-is-handed-over-is-still-observed

  // @use-case:daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.a-pid-already-gone-at-adoption-gets-an-honest-ending
  @Test func `a pid already gone at adoption gets an honest ending`() async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    let workers = try await MockInheritedWorkers(
      [stage.leftRunning(1)],
      records: stage.records,
      processes: processes,
    )
    workers.stop()
    let successor = DaemonRig(stage: stage, processes: processes)
    let (running, _) = successor.start()
    let session = await successor.attach()
    await session.greeted()

    try #require(await stage.ended(1))

    let ending = try #require(try await stage.records.read(DaemonStage.id(1))?.ending)
    #expect(ending.state == .lost)
    #expect(ending.exitStatus == nil)
    #expect(ending.reason?.contains("identity") == true)
    await successor.stop(running)
    await session.hangUp()
  }

  // @use-case:end daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.a-pid-already-gone-at-adoption-gets-an-honest-ending

  // @use-case:daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.a-second-daemon-observes-or-stops-a-real-inherited-sleep
  // @use-case:workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.an-adopted-worker-is-judged-by-its-exit
  @Test(arguments: [false, true])
  func `a second daemon observes or stops an inherited worker`(stop: Bool) async throws {
    let stage = try DaemonStage()
    let processes = MockProcessTable()
    // The predecessor is gone and only its record and its worker are left.
    let workers = try await MockInheritedWorkers(
      [stage.leftRunning(1)],
      records: stage.records,
      processes: processes,
    )
    let pid = try #require(workers.pids.first)
    let successor = DaemonRig(stage: stage, processes: processes)
    let (running, _) = successor.start()
    let session = await successor.attach()
    await session.greeted()

    let held = await successor.daemon.attachments.holding(DaemonStage.id(1))
    #expect(held?.handle != nil, "adoption must create a process handle")
    await processes.observing(atLeast: 1)
    #expect(processes.isAlive(pid), "adoption must observe a live process")

    if stop {
      await successor.stop(running)
      #expect(!processes.isAlive(pid), "successor stop must end the pid")
    } else {
      workers.stop()
      try #require(await stage.completed(1), "successor must write the unobserved natural ending")
      let ending = try #require(try await stage.records.read(DaemonStage.id(1))?.ending)
      #expect(ending.state == .succeeded)
      #expect(ending.exitStatus == 0)
      #expect(ending.reason == "adopted process exited")
      await successor.stop(running)
    }
    await session.hangUp()
  }
  // @use-case:end workers.process.what-the-child-left-unread-is-counted-when-it-ends#unit-tests.an-adopted-worker-is-judged-by-its-exit
  // @use-case:end daemon.inheritance.adopted-workers-are-observed-and-stopped#unit-tests.a-second-daemon-observes-or-stops-a-real-inherited-sleep
}

private extension AdoptedWorkersAreObservedAndStoppedTests {
  /// Returns once either wait has.
  static func firstOf(
    _ one: @escaping @Sendable () async -> Void,
    or other: @escaping @Sendable () async -> Void,
  ) async {
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await one() }
      group.addTask { await other() }
      await group.next()
      group.cancelAll()
    }
  }

  /// A record left running whose worker leads a group of two, both of which
  /// ignore TERM.
  func inheritAGroupIgnoringTerm(
    _ stage: DaemonStage,
    processes: MockProcessTable,
  ) async throws -> (leader: Int32, child: Int32) {
    let leader = processes.start(ignoresTerm: true)
    let child = processes.start(group: leader, ignoresTerm: true)
    var record = stage.leftRunning(1)
    record.pid = leader
    record.processStartTime = processes.birth(of: leader)
    record.launchFiles = []
    try await stage.records.create(record)
    return (leader, child)
  }
}
