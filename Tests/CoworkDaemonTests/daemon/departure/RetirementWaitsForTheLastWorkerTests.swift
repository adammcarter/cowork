import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Retiring is the graceful departure and its whole nature is that it waits.
/// Swapping code under live work is the one thing it exists to prevent, so the
/// cost — the new build waiting — is the accepted one.
@Suite("daemon.departure.retirement-waits-for-the-last-worker", .timeLimit(.minutes(1)))
struct RetirementWaitsForTheLastWorkerTests {
  // @use-case:daemon.departure.retirement-waits-for-the-last-worker#unit-tests.it-stays-while-any-worker-is-live-and-goes-the-moment-the-last-one-settles
  @Test func `it stays while any worker is live and goes the moment the last one settles`()
    async throws
  {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    await session.ask(.start(stage.request(2), row: "c"))
    try #require(await stage.spawned(2))
    #expect(await stage.daemon.attachments.liveCount == 2)
    for number in 1 ... 2 {
      await stage.daemon.attachments.launchComplete(DaemonStage.id(number))
    }

    await stage.daemon.attachments.retire(because: "a newer cowork is installed")
    #expect(await turnsQuietly(stage.clock, by: .seconds(3600), laps: 24, parked: 1) {
      await departed.until { $0.hasGone }
    })
    #expect(await departed.hasGone == false, "two live")

    await stage.finish(0)
    try #require(await stage.completed(1))
    #expect(await turnsQuietly(stage.clock, by: .seconds(3600), laps: 24, parked: 1) {
      await departed.until { $0.hasGone }
    })
    #expect(await departed.hasGone == false, "one still live")

    await stage.finish(1)
    #expect(await ticking(stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })
    #expect(await running.value == .retired("a newer cowork is installed"))
  }

  // @use-case:end daemon.departure.retirement-waits-for-the-last-worker#unit-tests.it-stays-while-any-worker-is-live-and-goes-the-moment-the-last-one-settles

  // @use-case:daemon.departure.retirement-waits-for-the-last-worker#unit-tests.a-worker-that-ended-before-the-retirement-does-not-hold-it
  @Test func `a worker that ended before the retirement does not hold it`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    let session = await stage.attach(stage.hello())
    await session.greeted()
    await session.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawned(1))
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    await stage.finish(0)
    try #require(await stage.completed(1))

    await stage.daemon.attachments.retire(because: "nothing left")
    #expect(await ticking(stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })

    #expect(await running.value == .retired("nothing left"))
  }

  // @use-case:end daemon.departure.retirement-waits-for-the-last-worker#unit-tests.a-worker-that-ended-before-the-retirement-does-not-hold-it

  // @use-case:daemon.departure.retirement-waits-for-the-last-worker#unit-tests.retiring-with-nothing-live-at-all-leaves-at-once
  @Test func `retiring with nothing live at all leaves at once`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    await stage.journal.reached("accept")

    await stage.daemon.attachments.retire(because: "asked to")
    #expect(await ticking(stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })

    #expect(await running.value == .retired("asked to"))
  }
  // @use-case:end daemon.departure.retirement-waits-for-the-last-worker#unit-tests.retiring-with-nothing-live-at-all-leaves-at-once
}
