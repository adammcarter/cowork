import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A reconnect is a hang-up followed by a new connection from the same place,
/// and the greeting is the daemon's one chance to say what the session will
/// find still running. Its own, and nobody else's.
@Suite("daemon.sessions.a-reconnecting-session-finds-its-own-work", .timeLimit(.minutes(1)))
struct AReconnectingSessionFindsItsOwnWorkTests {
  // @use-case:daemon.sessions.a-reconnecting-session-finds-its-own-work#unit-tests.a-session-that-reconnects-is-told-the-work-of-its-own-still-running
  @Test func `a session that reconnects is told the work of its own still running`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let first = await stage.attach(stage.hello(session: "s_one"))
    await first.greeted()
    await first.ask(.start(stage.request(1), row: "c"))
    await first.ask(.start(stage.request(2), row: "c"))
    try #require(await stage.spawner.until { $0.handles.count == 2 })
    #expect(await stage.daemon.attachments.liveCount == 2)
    await first.hangUp()

    let again = await stage.attach(stage.hello(session: "s_one"))
    await again.greeted()

    #expect(await again.greeting == .serving(
      notes: [], resuming: [DaemonStage.id(1), DaemonStage.id(2)].sorted { $0.value < $1.value },
    ))
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.a-reconnecting-session-finds-its-own-work#unit-tests.a-session-that-reconnects-is-told-the-work-of-its-own-still-running

  // @use-case:daemon.sessions.a-reconnecting-session-finds-its-own-work#unit-tests.another-session-is-told-nothing-of-it
  @Test func `another session is told nothing of it`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let one = await stage.attach(stage.hello(session: "s_one"))
    await one.greeted()
    await one.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawner.until { $0.handles.count == 1 })
    #expect(await stage.daemon.attachments.liveCount == 1)

    let other = await stage.attach(stage.hello(session: "s_other"))
    await other.greeted()

    #expect(await other.greeting == .serving(notes: [], resuming: []))
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.a-reconnecting-session-finds-its-own-work#unit-tests.another-session-is-told-nothing-of-it

  // @use-case:daemon.sessions.a-reconnecting-session-finds-its-own-work#unit-tests.a-session-with-nothing-live-is-told-of-nothing
  @Test func `a session with nothing live is told of nothing`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let first = await stage.attach(stage.hello(session: "s_one"))
    await first.greeted()
    await first.hangUp()

    let again = await stage.attach(stage.hello(session: "s_one"))
    await again.greeted()

    #expect(await again.greeting == .serving(notes: [], resuming: []))
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.a-reconnecting-session-finds-its-own-work#unit-tests.a-session-with-nothing-live-is-told-of-nothing

  // @use-case:daemon.sessions.a-reconnecting-session-finds-its-own-work#unit-tests.a-session-finds-work-it-inherited-as-readily-as-work-it-started
  @Test func `a session finds work it inherited as readily as work it started`() async throws {
    let processes = MockProcessTable()
    let stage = try DaemonStage(processes: processes)
    _ = try await MockInheritedWorkers(
      [stage.leftRunning(1, session: "s_one")],
      records: stage.records,
      processes: processes,
    )
    let running = stage.start()
    await stage.journal.reached("accept")
    #expect(await stage.daemon.attachments.liveCount == 1)

    let session = await stage.attach(stage.hello(session: "s_one"))
    await session.greeted()

    #expect(await session.greeting == .serving(notes: [], resuming: [DaemonStage.id(1)]))
    await stage.stop(running)
  }
  // @use-case:end daemon.sessions.a-reconnecting-session-finds-its-own-work#unit-tests.a-session-finds-work-it-inherited-as-readily-as-work-it-started
}
