import CoworkContract
import CoworkWorkers
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// **This is where three lanes lost forty-five minutes of work on 2026-09-03.**
/// The line that stood here shut the session's work down on hang-up, because
/// that is what a cowork server dying with its session had always meant. It
/// stopped being true the moment the daemon landed: the process is still
/// running, still holding the pipes, and a reconnect is a hang-up followed by a
/// new connection from the same place.
@Suite("daemon.sessions.a-hangup-leaves-the-workers-running", .timeLimit(.minutes(1)))
struct AHangupLeavesTheWorkersRunningTests {
  // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.hanging-up-stops-nothing-and-the-record-still-reads-running
  @Test func `hanging up stops nothing and the record still reads running`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(session: "s_one"))
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawner.until { $0.handles.count == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))

    await session.hangUp()
    // Closed only after the daemon has let the session go.
    try #require(await session.until { $0.closes == 1 })

    #expect(await stage.spawner.handles[0].stopped == false, "the worker was not signalled")
    #expect(await stage.stillRunning() == [DaemonStage.id(1)])
    #expect(await stage.daemon.attachments.live(for: "s_one") == [DaemonStage.id(1)])
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.hanging-up-stops-nothing-and-the-record-still-reads-running

  // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.work-orphaned-by-a-hang-up-still-holds-a-retiring-daemon
  @Test func `work orphaned by a hang-up still holds a retiring daemon`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawner.until { $0.handles.count == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    await session.hangUp()
    try #require(await session.until { $0.closes == 1 })

    await stage.daemon.attachments.retire(because: "a newer cowork is installed")
    #expect(await turnsQuietly(stage.clock, by: .seconds(3600), laps: 24, parked: 1) {
      await departed.until { $0.hasGone }
    })

    #expect(await departed.hasGone == false, "an orphaned worker still counts")
    await stage.finish(0)
    try #require(await ticking(stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })
    #expect(await running.value == .retired("a newer cowork is installed"))
  }

  // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.work-orphaned-by-a-hang-up-still-holds-a-retiring-daemon

  // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.hanging-up-with-nothing-running-or-twice-changes-nothing
  @Test func `hanging up with nothing running, or twice, changes nothing`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    await session.greeted()

    await session.hangUp()
    await session.hangUp()
    try #require(await session.until { $0.closes == 1 })

    #expect(await stage.daemon.attachments.liveCount == 0)
    #expect(await session.greetings.count == 1)
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.hanging-up-with-nothing-running-or-twice-changes-nothing

  // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.an-attached-worker-is-stopped-once-the-grace-runs-out
  @Test func `an attached worker is stopped once the grace runs out`() async throws {
    let clock = ManualClock()
    let (attachments, worker) = try await Self.labelledSessionHolding(attached: true, on: clock)

    await attachments.detach(Self.label)
    await clock.parked(atLeast: 1)
    #expect(clock.sleeping == 1, "the grace is running")
    clock.advance(by: .seconds(29))
    #expect(await !worker.cancelled, "inside the grace nothing is stopped")

    clock.advance(by: .seconds(1))
    #expect(await worker.until { $0.cancelled }, "stopped, as on exit")
  }

  // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.an-attached-worker-is-stopped-once-the-grace-runs-out

  // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.a-label-that-returns-inside-the-grace-keeps-its-attached-worker
  @Test func `a label that returns inside the grace keeps its attached worker`() async throws {
    let clock = ManualClock()
    let (attachments, worker) = try await Self.labelledSessionHolding(attached: true, on: clock)

    await attachments.detach(Self.label)
    await clock.parked(atLeast: 1)
    clock.advance(by: .seconds(29))
    try await attachments.attach(Self.hello(pid: 902))
    // Cancelling a parked grace takes it off the dial before `attach` returns.
    #expect(clock.sleeping == 0, "the return ends the grace")
    clock.advance(by: .seconds(3600))

    #expect(await !worker.cancelled)
    #expect(await attachments.live(for: Self.label) == [worker.id])
  }

  // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.a-label-that-returns-inside-the-grace-keeps-its-attached-worker

  // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.a-second-hang-up-gets-a-whole-grace-of-its-own
  @Test func `a second hang-up gets a whole grace of its own`() async throws {
    let clock = ManualClock()
    let (attachments, worker) = try await Self.labelledSessionHolding(attached: true, on: clock)

    await attachments.detach(Self.label)
    await clock.parked(atLeast: 1)
    clock.advance(by: .seconds(20))
    try await attachments.attach(Self.hello(pid: 902))
    #expect(clock.sleeping == 0, "the first grace is over")
    await attachments.detach(Self.label)
    await clock.parked(atLeast: 1)
    #expect(clock.sleeping == 1, "one grace, the second one")
    clock.advance(by: .seconds(15))
    #expect(await !worker.cancelled, "the first grace's end is not the second's")

    clock.advance(by: .seconds(15))
    #expect(await worker.until { $0.cancelled })
  }

  // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.a-second-hang-up-gets-a-whole-grace-of-its-own

  // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.a-session-that-is-not-labelled-is-stopped-at-once-as-on-exit
  @Test(arguments: [
    ("filed under its process", nil as String?),
    ("filed under its own COWORK_SESSION", "s_own"),
  ])
  func `a session that is not labelled is stopped at once, as on exit`(
    _ what: String,
    session: String?,
  ) async throws {
    let clock = ManualClock()
    let attachments = Attachments(clock: clock)
    let hello = try DaemonStage().hello(session: session, pid: 903)
    await attachments.attach(hello)
    let worker = MockControlledLaunch(id: DaemonStage.id(1))
    await attachments.take(HeldDispatch(
      id: worker.id,
      session: hello.origin.session,
      handle: worker,
      attached: true,
    ))

    await attachments.detach(hello.origin.session)

    #expect(await worker.cancelled, "\(what)")
    #expect(clock.sleeping == 0, "\(what): no grace")
  }

  // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.a-session-that-is-not-labelled-is-stopped-at-once-as-on-exit

  // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.a-labelled-hang-up-with-only-detached-work-starts-no-grace
  @Test func `a labelled hang-up with only detached work starts no grace`() async throws {
    let clock = ManualClock()
    let (attachments, worker) = try await Self.labelledSessionHolding(attached: false, on: clock)

    await attachments.detach(Self.label)
    clock.advance(by: .seconds(3600))

    #expect(clock.sleeping == 0)
    #expect(await !worker.cancelled)
  }
  // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.a-labelled-hang-up-with-only-detached-work-starts-no-grace
}

private extension AHangupLeavesTheWorkersRunningTests {
  static let label = "conversation-1"

  static func hello(pid: Int32 = 901) throws -> SessionHello {
    try DaemonStage().hello(session: nil, pid: pid, lineage: label)
  }

  /// A labelled session, attached once, holding one worker, its grace running
  /// on the given clock.
  static func labelledSessionHolding(
    attached: Bool,
    on clock: ManualClock,
  ) async throws -> (Attachments, MockControlledLaunch) {
    let attachments = Attachments(clock: clock)
    try await attachments.attach(hello())
    let worker = MockControlledLaunch(id: DaemonStage.id(1))
    await attachments.take(HeldDispatch(
      id: worker.id,
      session: label,
      handle: worker,
      attached: attached,
    ))
    return (attachments, worker)
  }
}
