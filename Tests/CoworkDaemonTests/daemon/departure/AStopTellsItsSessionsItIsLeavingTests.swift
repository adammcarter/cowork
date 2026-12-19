import CoworkContract
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("daemon.departure.a-stop-tells-its-sessions-it-is-leaving", .timeLimit(.minutes(1)))
struct AStopTellsItsSessionsItIsLeavingTests {
  // @use-case:daemon.departure.a-stop-tells-its-sessions-it-is-leaving#unit-tests.told-before-the-close
  @Test func `a stopped daemon tells its served session before it closes it`() async throws {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")
    let session = await stage.attach(stage.hello())
    await session.greeted()

    await stage.stop(running)

    #expect(await session.notices == ["cowork was stopped"])
    #expect(await session.heard == ["greeting", "notice", "close"])
  }

  // @use-case:end daemon.departure.a-stop-tells-its-sessions-it-is-leaving#unit-tests.told-before-the-close

  // @use-case:daemon.departure.a-stop-tells-its-sessions-it-is-leaving#unit-tests.said-in-the-wire-s-own-shape
  @Test func `the notice is one of this wire's greetings, never an answer or JSON-RPC`() throws {
    let said = try WireCoder().encode(Greeting.leaving(reason: "why"))
    let line = String(decoding: said, as: UTF8.self)

    #expect(try WireCoder().decode(Greeting.self, from: line) == .leaving(reason: "why"))
    #expect((try? WireCoder().decode(SessionAnswer.self, from: line)) == nil)
    #expect(!line.contains("jsonrpc"))
  }

  // @use-case:end daemon.departure.a-stop-tells-its-sessions-it-is-leaving#unit-tests.said-in-the-wire-s-own-shape

  // @use-case:daemon.departure.a-stop-tells-its-sessions-it-is-leaving#unit-tests.a-retiring-daemon-says-nothing
  @Test func `a daemon that retires sends no notice`() async throws {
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

    #expect(await session.notices.isEmpty)
    #expect(await session.closes >= 1)
  }

  // @use-case:end daemon.departure.a-stop-tells-its-sessions-it-is-leaving#unit-tests.a-retiring-daemon-says-nothing

  // @use-case:daemon.departure.a-stop-tells-its-sessions-it-is-leaving#unit-tests.after-the-greeting-never-instead
  @Test func `a notice for a session not yet greeted follows its greeting`() async throws {
    let session = try MemorySession(saying: DaemonStage().hello())
    let connection = ManagedConnection(session)

    await connection.leaving(because: Self.reason)
    #expect(await session.notices.isEmpty)
    await connection.say(.serving(notes: [], resuming: []))

    #expect(await session.heard == ["greeting", "notice"])
  }

  // @use-case:end daemon.departure.a-stop-tells-its-sessions-it-is-leaving#unit-tests.after-the-greeting-never-instead

  // @use-case:daemon.departure.a-stop-tells-its-sessions-it-is-leaving#unit-tests.a-refused-session-is-not-told
  @Test func `a session that was refused is not told`() async throws {
    let session = try MemorySession(saying: DaemonStage().hello())
    let connection = ManagedConnection(session)

    await connection.leaving(because: Self.reason)
    await connection.say(.refused(message: "no", status: 78))

    #expect(await session.heard == ["greeting"])
  }
  // @use-case:end daemon.departure.a-stop-tells-its-sessions-it-is-leaving#unit-tests.a-refused-session-is-not-told
}

private extension AStopTellsItsSessionsItIsLeavingTests {
  static let reason = "cowork was stopped"
}
