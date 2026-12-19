import Testing
import TestSupport
@testable import CoworkDaemon

@Suite("daemon.departure.a-stop-is-written-in-the-daemons-own-log", .timeLimit(.minutes(1)))
struct AStopIsWrittenInTheDaemonsOwnLogTests {
  // @use-case:daemon.departure.a-stop-is-written-in-the-daemons-own-log#unit-tests.one-line-for-a-stop
  @Test func `a stop serving two sessions writes one line naming why`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")
    let one = await stage.attach(stage.hello())
    let two = await stage.attach(stage.hello(session: "s_two", pid: 901))
    await one.greeted()
    await two.greeted()

    await stage.stop(running)

    #expect(await stage.log.lines == ["cowork: notice daemon.leaving detail=cowork was stopped"])
  }

  // @use-case:end daemon.departure.a-stop-is-written-in-the-daemons-own-log#unit-tests.one-line-for-a-stop

  // @use-case:daemon.departure.a-stop-is-written-in-the-daemons-own-log#unit-tests.a-retirement-writes-nothing
  @Test func `a daemon that retires writes nothing about leaving`() async throws {
    let stage = try DaemonStage()
    let (running, departed) = stage.startWatched()
    await stage.journal.reached("accept")
    let session = await stage.attach(stage.hello())
    await session.greeted()

    await stage.daemon.attachments.retire(because: "asked to")
    try #require(await ticking(stage.clock, by: .seconds(60)) {
      await departed.until { $0.hasGone }
    })
    _ = await running.value

    #expect(await stage.log.lines.isEmpty)
  }

  // @use-case:end daemon.departure.a-stop-is-written-in-the-daemons-own-log#unit-tests.a-retirement-writes-nothing

  // @use-case:daemon.departure.a-stop-is-written-in-the-daemons-own-log#unit-tests.a-stop-with-no-session-is-still-written
  @Test func `a stop with no session attached is still written`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")

    await stage.stop(running)

    #expect(await stage.log.lines == ["cowork: notice daemon.leaving detail=cowork was stopped"])
  }
  // @use-case:end daemon.departure.a-stop-is-written-in-the-daemons-own-log#unit-tests.a-stop-with-no-session-is-still-written
}
