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
@Suite("daemon.sessions.a-hangup-leaves-the-workers-running")
struct AHangupLeavesTheWorkersRunningTests {
  // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.hanging-up-stops-nothing-and-the-record-still-reads-running
  @Test func `hanging up stops nothing and the record still reads running`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(session: "s_one"))
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))

    await session.hangUp()
    #expect(await eventually { await session.closes == 1 })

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
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    await session.hangUp()
    #expect(await eventually { await session.closes == 1 })

    await stage.daemon.attachments.retire(because: "a newer cowork is installed")
    #expect(await turning(stage.clock, by: .seconds(3600), ticks: 24, until: { false }) == false)

    #expect(await departed.hasGone == false, "an orphaned worker still counts")
    await stage.finish(0)
    #expect(await turning(stage.clock, until: { await departed.hasGone }))
    #expect(await running.value == .retired("a newer cowork is installed"))
  }

  // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.work-orphaned-by-a-hang-up-still-holds-a-retiring-daemon

  // @use-case:daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.hanging-up-with-nothing-running-or-twice-changes-nothing
  @Test func `hanging up with nothing running, or twice, changes nothing`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })

    await session.hangUp()
    await session.hangUp()
    #expect(await eventually { await session.closes == 1 })

    #expect(await stage.daemon.attachments.liveCount == 0)
    #expect(await session.greetings.count == 1)
    await stage.stop(running)
  }
  // @use-case:end daemon.sessions.a-hangup-leaves-the-workers-running#unit-tests.hanging-up-with-nothing-running-or-twice-changes-nothing
}
