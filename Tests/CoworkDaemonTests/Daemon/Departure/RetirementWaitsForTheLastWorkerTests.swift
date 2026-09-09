//: @use-case:daemon.departure.retirement_waits_for_the_last_worker
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Retiring is the graceful departure and its whole nature is that it waits.
/// Swapping code under live work is the one thing it exists to prevent, so the
/// cost — the new build waiting — is the accepted one.
@Suite("daemon.departure.retirement_waits_for_the_last_worker")
struct RetirementWaitsForTheLastWorkerTests {
  @Test func `it stays while any worker is live and goes the moment the last one settles`()
    async throws
  {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    await session.ask(.start(stage.request(2), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 2 })
    for number in 1 ... 2 {
      await stage.daemon.attachments.launchComplete(DaemonStage.id(number))
    }

    await stage.daemon.attachments.retire(because: "a newer cowork is installed")
    #expect(await turning(stage.clock, by: .seconds(3600), ticks: 24, until: { false }) == false)
    #expect(await departed.hasGone == false, "two live")

    await stage.finish(0)
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    #expect(await turning(stage.clock, by: .seconds(3600), ticks: 24, until: { false }) == false)
    #expect(await departed.hasGone == false, "one still live")

    await stage.finish(1)
    #expect(await turning(stage.clock, until: { await departed.hasGone }))
    #expect(await running.value == .retired("a newer cowork is installed"))
  }

  @Test func `a worker that ended before the retirement does not hold it`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    await stage.finish(0)
    #expect(await eventually { await stage.daemon.attachments.liveCount == 0 })

    await stage.daemon.attachments.retire(because: "nothing left")
    #expect(await turning(stage.clock, until: { await departed.hasGone }))

    #expect(await running.value == .retired("nothing left"))
  }

  @Test func `retiring with nothing live at all leaves at once`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    #expect(await eventually { await stage.journal.noted("accept") })

    await stage.daemon.attachments.retire(because: "asked to")
    #expect(await turning(stage.clock, until: { await departed.hasGone }))

    #expect(await running.value == .retired("asked to"))
  }
}

//: @use-case:end daemon.departure.retirement_waits_for_the_last_worker
