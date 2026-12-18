import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Watched rather than checked at a convenient moment. The last worker of a
/// draining daemon may finish an hour after the session that asked it to retire
/// hung up, and nothing else would be awake to notice — the connection that
/// would have seen it left an hour ago.
///
/// Proved on the dial: the watch sleeps on whatever clock the daemon is given,
/// so the clock a daemon runs on is the only thing that wakes it.
@Suite("daemon.departure.retirement-is-watched-not-checked", .timeLimit(.minutes(1)))
struct RetirementIsWatchedNotCheckedTests {
  // @use-case:daemon.departure.retirement-is-watched-not-checked#unit-tests.nothing-wakes-the-daemon-but-the-watch-and-it-still-notices
  @Test func `nothing wakes the daemon but the watch, and it still notices`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    await stage.journal.reached("accept")

    // No connection, no session, no ask. Only time.
    await stage.daemon.attachments.retire(because: "a newer cowork is installed")
    try #require(await ticking(stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })

    #expect(await running.value == .retired("a newer cowork is installed"))
  }

  // @use-case:end daemon.departure.retirement-is-watched-not-checked#unit-tests.nothing-wakes-the-daemon-but-the-watch-and-it-still-notices

  // @use-case:daemon.departure.retirement-is-watched-not-checked#unit-tests.a-clock-that-has-not-moved-wakes-nothing
  @Test func `a clock that has not moved wakes nothing`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    await stage.journal.reached("accept")
    await stage.daemon.attachments.retire(because: "asked to")

    // The daemon is retired and holds nothing; only the dial keeps it here. Its
    // watch is asleep on the dial, and nothing has turned it.
    await stage.clock.parked(atLeast: 1)
    #expect(await departed.hasGone == false)

    try #require(await ticking(stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })
    _ = await running.value
  }

  // @use-case:end daemon.departure.retirement-is-watched-not-checked#unit-tests.a-clock-that-has-not-moved-wakes-nothing

  // @use-case:daemon.departure.retirement-is-watched-not-checked#unit-tests.a-fortnight-of-ticks-with-work-still-live-leaves-the-daemon-serving
  @Test func `a fortnight of ticks with work still live leaves the daemon serving`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawned(1))
    #expect(await stage.daemon.attachments.liveCount == 1)
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    await stage.daemon.attachments.retire(because: "asked to")

    #expect(await turnsQuietly(stage.clock, by: .seconds(3600), laps: 336, parked: 1) {
      await departed.until { $0.hasGone }
    })

    #expect(await departed.hasGone == false)
    #expect(stage.clock.date.timeIntervalSince1970 >= 1_700_000_000 + 14 * 24 * 60 * 60)
    await stage.finish(0)
    try #require(await ticking(stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })
    _ = await running.value
  }
  // @use-case:end daemon.departure.retirement-is-watched-not-checked#unit-tests.a-fortnight-of-ticks-with-work-still-live-leaves-the-daemon-serving
}
