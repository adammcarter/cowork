import CoworkContract
import CoworkDaemon
import CoworkTools
import CoworkTransport
import Testing
import TestSupport
@testable import CoworkCLI

@Suite("binary.connection.a-session-follows-its-lost-daemon-to-the-next")
struct ASessionFollowsItsLostDaemonToTheNextTests {
  // @use-case:binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.connects-again-at-once
  @Test(.timeLimit(.minutes(1)))
  func `a lost daemon is followed at once with the first hello`() async {
    let first = MockBinaryDaemon()
    let connector = MockDaemonConnector([MockBinaryDaemon()])
    let daemon = await follow(first, through: connector)

    await first.hangUp()
    var attempts = connector.attempts.makeAsyncIterator()

    #expect(await attempts.next() == ToolsRig.hello)
    await daemon.close()
  }

  // @use-case:end binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.connects-again-at-once

  // @use-case:binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.later-calls-reach-the-next-daemon
  @Test(.timeLimit(.minutes(1)))
  func `later calls are answered by the daemon it reached`() async throws {
    let next = MockBinaryDaemon()
    let first = MockBinaryDaemon()
    let connector = MockDaemonConnector([next])
    let daemon = await follow(first, through: connector)

    await first.hangUp()
    var attempts = connector.attempts.makeAsyncIterator()
    _ = await attempts.next()
    _ = try await daemon.call(Self.ask)

    #expect(await next.asks == 1)
    #expect(await first.asks == 0)
    await daemon.close()
  }

  // @use-case:end binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.later-calls-reach-the-next-daemon

  // @use-case:binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.a-broken-call-is-not-sent-again
  @Test(.timeLimit(.minutes(1)))
  func `a call broken with its wire fails and is not sent again`() async throws {
    let next = MockBinaryDaemon()
    let first = MockBinaryDaemon()
    let connector = MockDaemonConnector([next])
    let daemon = await follow(first, through: connector)

    await first.breakNextCall()

    await #expect(throws: WireFault.theFarEndHasGone) {
      try await daemon.call(Self.ask)
    }
    #expect(await next.asks == 0)
    #expect(await connector.connects == 0)
    await daemon.close()
  }

  // @use-case:end binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.a-broken-call-is-not-sent-again

  // @use-case:binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.an-unreachable-daemon-is-tried-again
  @Test(.timeLimit(.minutes(1)))
  func `an unreachable next daemon fails the call with its reason and is tried again`()
    async throws
  {
    let first = MockBinaryDaemon()
    let connector = MockDaemonConnector([])
    let daemon = await follow(first, through: connector)

    await first.hangUp()
    var attempts = connector.attempts.makeAsyncIterator()
    _ = await attempts.next()

    for _ in 0 ..< 2 {
      do {
        _ = try await daemon.call(Self.ask)
        Issue.record("a call answered with no daemon")
      } catch {
        #expect((error as? BinaryFailure)?.status == 69)
      }
    }
    #expect(await connector.connects == 3)
    await daemon.close()
  }

  // @use-case:end binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.an-unreachable-daemon-is-tried-again

  // @use-case:binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.closing-follows-nothing
  @Test(.timeLimit(.minutes(1)))
  func `a closed session follows no daemon`() async {
    let first = MockBinaryDaemon()
    let connector = MockDaemonConnector([MockBinaryDaemon()])
    let daemon = await follow(first, through: connector)

    await daemon.close()

    #expect(await first.closes == 1)
    #expect(await connector.connects == 0)
  }

  // @use-case:end binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.closing-follows-nothing

  // @use-case:binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.a-call-waits-for-the-connect-under-way
  @Test(.timeLimit(.minutes(1)))
  func `a call made while connecting again waits for that connection`() async throws {
    let next = MockBinaryDaemon()
    let first = MockBinaryDaemon()
    let connector = MockDaemonConnector([next], held: true)
    let daemon = await ReconnectingDaemon.following(
      first,
      hello: ToolsRig.hello,
      connector: connector,
    )

    await first.hangUp()
    var attempts = connector.attempts.makeAsyncIterator()
    _ = await attempts.next()
    let call = Task { try await daemon.call(Self.ask) }
    await connector.release()
    _ = try await call.value

    #expect(await next.asks == 1)
    await daemon.close()
  }
  // @use-case:end binary.connection.a-session-follows-its-lost-daemon-to-the-next#unit-tests.a-call-waits-for-the-connect-under-way
}

private extension ASessionFollowsItsLostDaemonToTheNextTests {
  static let ask = SessionAsk.status(request: "r", id: "d_status")

  func follow(
    _ first: MockBinaryDaemon,
    through connector: MockDaemonConnector,
  ) async -> ReconnectingDaemon {
    await ReconnectingDaemon.following(
      first,
      hello: ToolsRig.hello,
      connector: connector,
    )
  }
}
