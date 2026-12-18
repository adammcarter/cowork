import Darwin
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
/// Proved on the real signal and on the hand-delivered one alike. The real case
/// really sends this process a stop, with the disposition put back afterwards.
@Suite(
  "daemon.departure.a-stop-ends-every-worker-and-orphans-none",
  .serialized,
  .timeLimit(.minutes(1)),
)
struct AStopEndsEveryWorkerAndOrphansNoneTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:daemon.departure.a-stop-ends-every-worker-and-orphans-none#unit-tests.every-worker-is-ended-the-way-in-is-let-go-and-the-daemon-departs-stopped
  @Test(arguments: Adopter.allCases)
  func `every worker is ended, the way in is let go, and the daemon departs stopped`(
    adopter: Adopter,
  ) async throws {
    // Under a debugger a real SIGTERM is the debugger's to catch, and it stops
    // the run on it whatever this process would do. The fake proves the rule;
    // the real adopter is proved by `swift test`, where nothing intercepts.
    if adopter == .real, Debugger.isAttached {
      return
    }
    // Ignored up front in the real case: a stop that arrived before the watch
    // existed would kill the test runner outright, which is the very failure
    // this seam is here to end.
    if adopter == .real {
      signal(SIGTERM, SIG_IGN)
    }
    defer {
      if adopter == .real {
        signal(SIGTERM, SIG_DFL)
      }
    }
    let watcher = Self.watching(adopter)
    let processes = MockProcessTable()
    let stage = try DaemonStage(signals: watcher, processes: processes)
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

    try #require(await Self.deliverStop(adopter, watcher, until: departed))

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

// MARK: - Helpers

private extension AStopEndsEveryWorkerAndOrphansNoneTests {
  static func watching(_ adopter: Adopter) -> any SignalWatching {
    adopter == .real ? MockWatchedSignals(SignalWatcher(watching: SIGTERM)) : MockHandSignals()
  }

  /// Delivers one stop and answers once the daemon has gone. The real watch is
  /// installed by the daemon's own task, and a signal delivered before it
  /// exists is one nobody counted, so the real one is sent only once the watch
  /// says it is in place.
  static func deliverStop(
    _ adopter: Adopter, _ watcher: any SignalWatching, until departed: Departed,
  ) async -> Bool {
    switch adopter {
    case .real:
      guard let watched = watcher as? MockWatchedSignals, await watched.watched() else {
        return false
      }
      kill(getpid(), SIGTERM)
    case .fake:
      await (watcher as? MockHandSignals)?.deliverStop()
    }
    return await departed.until { $0.hasGone }
  }
}
