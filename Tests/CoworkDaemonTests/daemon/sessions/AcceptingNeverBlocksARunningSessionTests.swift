import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Accepting is the one place where one session's slowness could become
/// everybody's. A connection that never finishes saying who it is must hold up
/// nobody: every session is answered on a task of its own.
@Suite("daemon.sessions.accepting-never-blocks-a-running-session", .timeLimit(.minutes(1)))
struct AcceptingNeverBlocksARunningSessionTests {
  // @use-case:daemon.sessions.accepting-never-blocks-a-running-session#unit-tests.a-connection-that-never-says-who-it-is-holds-up-nobody
  @Test func `a connection that never says who it is holds up nobody`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")

    await stage.acceptor.hand(MemorySession(.stalls))
    let after = await stage.attach(stage.hello(session: "s_after"))

    await after.greeted()
    await after.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawner.until { $0.handles.count == 1 })
    #expect(await stage.daemon.attachments.liveCount == 1)
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.accepting-never-blocks-a-running-session#unit-tests.a-connection-that-never-says-who-it-is-holds-up-nobody

  // @use-case:daemon.sessions.accepting-never-blocks-a-running-session#unit-tests.a-worker-started-before-a-stall-goes-on-running-and-settles
  @Test func `a worker started before a stall goes on running and settles`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let before = await stage.attach(stage.hello(session: "s_before"))
    await before.greeted()
    await before.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawner.until { $0.handles.count == 1 })
    #expect(await stage.daemon.attachments.liveCount == 1)

    // The live count includes reservations; join the actual launch before stalling peers.
    await stage.daemon.attachments.launchComplete(DaemonStage.id(1))
    await stage.acceptor.hand(MemorySession(.stalls))
    await stage.acceptor.hand(MemorySession(.stalls))

    #expect(await stage.stillRunning() == [DaemonStage.id(1)])
    await stage.finish(0)
    try #require(await stage.held.holds(exactly: 0))
    #expect(await stage.daemon.attachments.liveCount == 0)
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.accepting-never-blocks-a-running-session#unit-tests.a-worker-started-before-a-stall-goes-on-running-and-settles

  // @use-case:daemon.sessions.accepting-never-blocks-a-running-session#unit-tests.two-connections-racing-to-attach-are-both-served
  @Test func `two connections racing to attach are both served`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")

    async let one = stage.attach(stage.hello(session: "s_one"))
    async let other = stage.attach(stage.hello(session: "s_other"))
    let sessions = await [one, other]

    for session in sessions {
      await session.greeted()
      #expect(await session.greeting == .serving(notes: [], resuming: []))
    }
    await stage.stop(running)
  }
  // @use-case:end daemon.sessions.accepting-never-blocks-a-running-session#unit-tests.two-connections-racing-to-attach-are-both-served
}
