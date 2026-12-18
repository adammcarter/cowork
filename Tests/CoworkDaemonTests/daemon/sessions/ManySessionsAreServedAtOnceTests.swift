import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// One cowork, shared by every session on the machine, without any of them
/// sharing each other's work.
@Suite("daemon.sessions.many-sessions-are-served-at-once", .timeLimit(.minutes(1)))
struct ManySessionsAreServedAtOnceTests {
  // @use-case:daemon.sessions.many-sessions-are-served-at-once#unit-tests.twenty-sessions-at-once-each-hold-exactly-their-own-worker
  @Test func `twenty sessions at once each hold exactly their own worker`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")

    var sessions: [(Int, MemorySession)] = []
    for number in 1 ... 20 {
      await sessions.append((number, stage.attach(stage.hello(session: "s_\(number)"))))
    }
    for (number, session) in sessions {
      await session.greeted()
      await session.ask(.start(stage.request(number), row: "c"))
    }
    try #require(await stage.spawner.until { $0.handles.count == 20 })
    #expect(await stage.daemon.attachments.liveCount == 20)

    for (number, session) in sessions {
      #expect(await session.greeting == .serving(notes: [], resuming: []))
      #expect(
        await stage.daemon.attachments.live(for: "s_\(number)")
          == [DaemonStage.id(number)],
        "session \(number) holds only its own",
      )
    }
    await stage.stop(running)
  }

  // @use-case:end daemon.sessions.many-sessions-are-served-at-once#unit-tests.twenty-sessions-at-once-each-hold-exactly-their-own-worker

  // @use-case:daemon.sessions.many-sessions-are-served-at-once#unit-tests.two-connections-from-one-session-share-that-session-s-work
  @Test func `two connections from one session share that session's work`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    let first = await stage.attach(stage.hello(session: "s_one", pid: 1))
    let second = await stage.attach(stage.hello(session: "s_one", pid: 2))
    await second.greeted()

    await first.ask(.start(stage.request(1), row: "c"))
    try #require(await stage.spawner.until { $0.handles.count == 1 })
    #expect(await stage.daemon.attachments.liveCount == 1)
    await second.ask(.start(stage.request(2), row: "c"))
    try #require(await stage.spawner.until { $0.handles.count == 2 })
    #expect(await stage.daemon.attachments.liveCount == 2)

    #expect(await stage.daemon.attachments.live(for: "s_one").count == 2)
    // Either connection may cancel the session's own work: it is the session's.
    await second.ask(.cancel(DaemonStage.id(1)))
    try #require(await second.served())
    #expect(await stage.daemon.attachments.liveCount == 1)
    #expect(await stage.daemon.attachments.live(for: "s_one") == [DaemonStage.id(2)])
    await stage.stop(running)
  }
  // @use-case:end daemon.sessions.many-sessions-are-served-at-once#unit-tests.two-connections-from-one-session-share-that-session-s-work
}
