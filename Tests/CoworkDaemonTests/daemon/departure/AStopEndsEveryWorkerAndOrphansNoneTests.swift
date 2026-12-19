import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// **The operator's stop, and it must not orphan.** A bare stop signal kills
/// the process outright with no Swift running, so until this existed a daemon
/// stopped by hand left every worker it held alive with a record still reading
/// running — reconciled hours later by whichever cowork next swept the root, as
/// owner loss. That was never a decision anybody made.
///
/// Proved here on a hand-delivered stop, so no signal reaches this process. The
/// real signal, through the real watch, is proved on the real binary by
/// `scripts/tests/stop-signal-journey.py`.
@Suite("daemon.departure.a-stop-ends-every-worker-and-orphans-none", .timeLimit(.minutes(1)))
struct AStopEndsEveryWorkerAndOrphansNoneTests {
  // @use-case:daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.every-worker-is-ended-the-way-in-is-let-go-and-the-daemon-departs-stopped
  @Test func `every worker is ended, the way in is let go, and the daemon departs stopped`(
  ) async throws {
    let processes = MockProcessTable()
    let stage = try DaemonStage(processes: processes)
    _ = try await MockInheritedWorkers(
      [stage.leftRunning(9, session: "s_inherited")],
      records: stage.records,
      processes: processes,
    )
    let (running, departed) = stage.startWatched()
    await stage.journal.reached("accept")
    #expect(await stage.daemon.attachments.liveCount == 1)
    for number in 1 ... 3 {
      let session = await stage.attach(stage.hello(session: "s_\(number)"))
      await session.greeted()
      await session.ask(.start(stage.request(number), row: "c"))
    }
    try #require(await stage.spawned(3))
    #expect(await stage.daemon.attachments.liveCount == 4)

    await stage.signals.deliverStop()
    try #require(await departed.until { $0.hasGone })

    #expect(await running.value == .stopped)
    #expect(await stage.stillRunning().isEmpty, "nothing orphaned")
    #expect(try await stage.records.uncompleted().isEmpty)
    #expect(await stage.acceptor.releases >= 1, "the way in goes first")
    for index in 0 ..< 3 {
      #expect(await stage.spawner.handles[index].stopped, "worker \(index) was signalled")
    }
  }

  // @use-case:end daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.every-worker-is-ended-the-way-in-is-let-go-and-the-daemon-departs-stopped

  // @use-case:daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.cancelling-run-drains-before-releasing-ownership-and-joins-connections
  @Test func `cancelling run drains before releasing ownership and joins connections`(
  ) async throws {
    let stage = try DaemonStage()
    let cancellation = Suspension()
    let launches = MockControlledLaunchers(records: stage.records, cancellation: cancellation)
    let rig = DaemonRig(stage: stage, launchers: launches)
    let (running, departed) = rig.start()
    let session = await rig.attach()
    let stalled = MemorySession(.stalls)
    await rig.acceptor.hand(stalled)
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await launches.until { $0.handles.count == 1 })

    running.cancel()
    // The ending is written before any worker is signalled, and the signal is
    // held: nothing past it can have happened yet.
    try #require(await stage.ended(1))
    #expect(await rig.daemon.attachments.stopping)
    #expect(await departed.hasGone == false)
    #expect(await rig.acceptor.releases == 0, "lease stays until cancellation joins")
    await cancellation.release()
    #expect(await running.value == .stopped)
    #expect(await launches.handles.first?.cancelled == true)
    #expect(await session.closes == 1)
    #expect(await stalled.closes == 1, "even a connection stalled in hello is joined")
    await session.ask(.start(stage.request(2), row: "c"))
    #expect(await launches.handles.count == 1)
    #expect(await rig.acceptor.releases == 1)
    // Clean up the unfixed implementation's discarded connection tasks too.
    await session.hangUp()
    for handle in await launches.handles {
      await handle.finish()
    }
  }

  // @use-case:end daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.cancelling-run-drains-before-releasing-ownership-and-joins-connections

  // @use-case:daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.a-stop-with-nothing-running-departs-at-once-and-changes-nothing
  @Test func `a stop with nothing running departs at once and changes nothing`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")

    #expect(await stage.stop(running) == .stopped)
    #expect(try await stage.records.list().isEmpty)
  }

  // @use-case:end daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.a-stop-with-nothing-running-departs-at-once-and-changes-nothing

  // @use-case:daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.a-second-stop-changes-nothing
  @Test func `a second stop changes nothing`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawned(1))
    #expect(await stage.daemon.attachments.liveCount == 1)

    await stage.signals.deliverStop()
    await stage.signals.deliverStop()

    #expect(await running.value == .stopped)
    #expect(await stage.stillRunning().isEmpty)
    #expect(try await stage.records.read(DaemonStage.id(1))?.ending?.reason
      == "cowork was stopped")
  }

  // @use-case:end daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.a-second-stop-changes-nothing

  // @use-case:daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.a-stop-while-the-daemon-is-already-retiring-still-ends-everything
  @Test func `a stop while the daemon is already retiring still ends everything`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawned(1))
    #expect(await stage.daemon.attachments.liveCount == 1)
    await stage.daemon.attachments.retire(because: "a newer cowork is installed")

    #expect(await stage.stop(running) == .stopped, "stopping does not wait")
    #expect(await stage.stillRunning().isEmpty)
  }
  // @use-case:end daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.a-stop-while-the-daemon-is-already-retiring-still-ends-everything
}
