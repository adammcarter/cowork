import CoworkRecords
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Live work belongs to the SESSION and is held by the daemon. What starts it
/// is a connection; what owes it an ending is the process.
@Suite("daemon.sessions.the-daemon-holds-the-live-work-not-the-connection")
struct TheDaemonHoldsTheLiveWorkNotTheConnectionTests {
  // @use-case:daemon.sessions.the-daemon-holds-the-live-work-not-the-connection#unit-tests.every-worker-a-session-starts-is-live-work-of-the-daemon-filed-under-it
  @Test func `every worker a session starts is live work of the daemon, filed under it`()
    async throws
  {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello(session: "s_one"))
    #expect(await eventually { await session.greeting != nil })

    for number in 1 ... 3 {
      await session.ask(.start(stage.request(number), row: "c"))
    }
    #expect(await eventually { await stage.daemon.attachments.liveCount == 3 })
    for number in 1 ... 3 {
      await stage.daemon.attachments.launchComplete(DaemonStage.id(number))
    }

    #expect(await stage.daemon.attachments.live(for: "s_one")
      == [1, 2, 3].map { DaemonStage.id($0) }.sorted { $0.value < $1.value })
    #expect(await stage.stillRunning().count == 3)
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.the-daemon-holds-the-live-work-not-the-connection#unit-tests.every-worker-a-session-starts-is-live-work-of-the-daemon-filed-under-it

  // @use-case:daemon.sessions.the-daemon-holds-the-live-work-not-the-connection#unit-tests.a-worker-that-ends-by-itself-stops-being-live-work
  @Test func `a worker that ends by itself stops being live work`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))

    await stage.finish(0)

    #expect(await eventually { await stage.daemon.attachments.liveCount == 0 })
    #expect(await stage.stillRunning().isEmpty)
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.the-daemon-holds-the-live-work-not-the-connection#unit-tests.a-worker-that-ends-by-itself-stops-being-live-work

  // @use-case:daemon.sessions.the-daemon-holds-the-live-work-not-the-connection#unit-tests.a-worker-the-session-cancels-ends-as-cancelled-and-is-let-go
  @Test func `a worker the session cancels ends as cancelled and is let go`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })
    await session.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })

    await session.ask(.cancel(DaemonStage.id(1)))

    #expect(await eventually { await stage.daemon.attachments.liveCount == 0 })
    #expect(try await stage.records.read(DaemonStage.id(1))?.ending?.state == .cancelled)
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.the-daemon-holds-the-live-work-not-the-connection#unit-tests.a-worker-the-session-cancels-ends-as-cancelled-and-is-let-go

  // @use-case:daemon.sessions.the-daemon-holds-the-live-work-not-the-connection#unit-tests.a-session-cannot-cancel-work-it-did-not-start
  @Test func `a session cannot cancel work it did not start`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let one = await stage.attach(stage.hello(session: "s_one"))
    let other = await stage.attach(stage.hello(session: "s_other"))
    #expect(await eventually { await other.greeting != nil })
    await one.ask(.start(stage.request(1), row: "c"))
    #expect(await eventually { await stage.daemon.attachments.liveCount == 1 })

    await other.ask(.cancel(DaemonStage.id(1)))

    #expect(await eventually(within: .milliseconds(200)) {
      await stage.daemon.attachments.liveCount == 0
    } == false)
    #expect(await stage.daemon.attachments.live(for: "s_one") == [DaemonStage.id(1)])
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.the-daemon-holds-the-live-work-not-the-connection#unit-tests.a-session-cannot-cancel-work-it-did-not-start

  // @use-case:daemon.sessions.the-daemon-holds-the-live-work-not-the-connection#unit-tests.a-launch-the-configuration-refuses-is-never-held
  @Test func `a launch the configuration refuses is never held`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let session = await stage.attach(stage.hello())
    #expect(await eventually { await session.greeting != nil })

    await session.ask(.start(stage.request(1), row: "no-such-row"))

    #expect(await eventually(within: .milliseconds(200)) {
      await stage.daemon.attachments.liveCount > 0
    } == false)
    #expect(await stage.stillRunning().isEmpty)
    await stage.stop(running)
  }
  // @use-case:end daemon.sessions.the-daemon-holds-the-live-work-not-the-connection#unit-tests.a-launch-the-configuration-refuses-is-never-held
}
