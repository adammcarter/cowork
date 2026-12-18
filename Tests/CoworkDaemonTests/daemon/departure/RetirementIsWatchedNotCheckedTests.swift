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
/// Proved on the real clock and on the dial alike, so the daemon tests that run
/// in a millisecond are proving something true of the clock a daemon runs on.
@Suite("daemon.departure.retirement-is-watched-not-checked")
struct RetirementIsWatchedNotCheckedTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:daemon.departure.retirement-is-watched-not-checked#unit-tests.nothing-wakes-the-daemon-but-the-watch-and-it-still-notices
  @Test(arguments: Adopter.allCases)
  func `nothing wakes the daemon but the watch, and it still notices`(
    adopter: Adopter,
  ) async throws {
    let stage = try Self.stage(adopter)
    let (running, departed) = stage.startWatched()
    #expect(await eventually { await stage.journal.noted("accept") })

    // No connection, no session, no ask. Only time.
    await stage.daemon.attachments.retire(because: "a newer cowork is installed")
    switch adopter {
    case .real:
      #expect(await eventually { await departed.hasGone })
    case .fake:
      #expect(await turning(stage.clock, until: { await departed.hasGone }))
    }

    #expect(await running.value == .retired("a newer cowork is installed"))
  }

  // @use-case:end daemon.departure.retirement-is-watched-not-checked#unit-tests.nothing-wakes-the-daemon-but-the-watch-and-it-still-notices

  // @use-case:daemon.departure.retirement-is-watched-not-checked#unit-tests.a-clock-that-has-not-moved-wakes-nothing
  @Test func `a clock that has not moved wakes nothing`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    #expect(await eventually { await stage.journal.noted("accept") })
    await stage.daemon.attachments.retire(because: "asked to")

    // The daemon is retired and holds nothing; only the dial keeps it here.
    #expect(await eventually(within: .milliseconds(200)) { await departed.hasGone } == false)

    #expect(await turning(stage.clock, until: { await departed.hasGone }))
    _ = await running.value
  }

  // @use-case:end daemon.departure.retirement-is-watched-not-checked#unit-tests.a-clock-that-has-not-moved-wakes-nothing

  // @use-case:daemon.departure.retirement-is-watched-not-checked#unit-tests.a-fortnight-of-ticks-with-work-still-live-leaves-the-daemon-serving
  @Test func `a fortnight of ticks with work still live leaves the daemon serving`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    await stage.daemon.attachments.retire(because: "asked to")

    #expect(await turning(stage.clock, by: .seconds(3600), ticks: 336, until: { false }) == false)

    #expect(await departed.hasGone == false)
    #expect(stage.clock.date.timeIntervalSince1970 >= 1_700_000_000 + 14 * 24 * 60 * 60)
    await stage.finish(0)
    #expect(await turning(stage.clock, until: { await departed.hasGone }))
    _ = await running.value
  }
  // @use-case:end daemon.departure.retirement-is-watched-not-checked#unit-tests.a-fortnight-of-ticks-with-work-still-live-leaves-the-daemon-serving
}

// MARK: - Helpers

private extension RetirementIsWatchedNotCheckedTests {
  static func stage(_ adopter: Adopter) throws -> DaemonStage {
    switch adopter {
    case .real:
      // A real clock, and a watch short enough that a test does not wait on a
      // daemon's production cadence.
      try DaemonStage(
        clocking: ContinuousClock(),
        wall: SystemClock(),
        watchingEvery: .milliseconds(5),
      )
    case .fake:
      try DaemonStage()
    }
  }
}
