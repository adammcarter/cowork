import CoworkContract
import CoworkRecords
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Nothing about a connection that has not said who it is is known, so nothing
/// about it may be assumed. It becomes no session: no configuration is read for
/// it and nothing is launched. Nothing is said back either — there is nobody on
/// the other end of a connection like that to say it to.
@Suite("wire.hello.a-first-line-that-is-not-a-hello-is-refused", .timeLimit(.minutes(1)))
struct AFirstLineThatIsNotAHelloIsRefusedTests {
  // @use-case:wire.hello.a-first-line-that-is-not-a-hello-is-refused#unit-tests.an-ask-as-the-first-line-is-refused-before-anything-else-happens
  @Test func `an ask as the first line is refused before anything else happens`() async throws {
    let channel = MemoryChannel()
    try channel.arrive(WireCoder().encode(SessionAsk.cancel(DaemonStage.id(1)))
      + [UInt8(ascii: "\n")])

    await #expect(throws: AttachRefusal.saidSomethingThatIsNotAHello) {
      try await SocketSession(
        over: channel,
        clock: ManualClock(),
        failures: MemoryFailureReporter(),
      ).hello()
    }
    #expect(channel.pushed.isEmpty, "and nothing is said back")
  }

  // @use-case:end wire.hello.a-first-line-that-is-not-a-hello-is-refused#unit-tests.an-ask-as-the-first-line-is-refused-before-anything-else-happens

  // @use-case:wire.hello.a-first-line-that-is-not-a-hello-is-refused#unit-tests.a-first-line-that-is-not-a-hello-is-refused-by-name
  @Test(arguments: [
    ("text that is not JSON", "not a hello"),
    ("JSON that is not a hello", "{\"hello\":\"there\"}"),
    ("a hello missing what it must state", "{\"processID\":900}"),
    ("an array", "[]"),
    ("a bare number", "7"),
  ]) func `a first line that is not a hello is refused by name`(
    _ what: String, line: String,
  ) async {
    let channel = MemoryChannel()
    channel.arrive(Array("\(line)\n".utf8))

    await #expect(throws: AttachRefusal.saidSomethingThatIsNotAHello, "\(what)") {
      try await SocketSession(
        over: channel,
        clock: ManualClock(),
        failures: MemoryFailureReporter(),
      ).hello()
    }
  }

  // @use-case:end wire.hello.a-first-line-that-is-not-a-hello-is-refused#unit-tests.a-first-line-that-is-not-a-hello-is-refused-by-name

  // @use-case:wire.hello.a-first-line-that-is-not-a-hello-is-refused#unit-tests.a-first-line-that-never-ends-is-refused-as-such-rather-than-buffered
  @Test func `a first line that never ends is refused as such rather than buffered`() async {
    let channel = MemoryChannel()
    let session = SocketSession(over: channel, through: WriteTurns(), clock: ManualClock())
    channel.arrive(Array(repeating: UInt8(ascii: "x"), count: LineFrames.ceiling + 1))

    await #expect(throws: AttachRefusal.saidTooMuchBeforeItsFirstNewline) {
      try await session.hello()
    }
  }

  // @use-case:end wire.hello.a-first-line-that-is-not-a-hello-is-refused#unit-tests.a-first-line-that-never-ends-is-refused-as-such-rather-than-buffered

  // @use-case:wire.hello.a-first-line-that-is-not-a-hello-is-refused#unit-tests.hostile-first-lines-are-refused-never-half-read
  @Test func `hostile first lines are refused, never half-read`() async {
    for hostile in Hostile.strings where !hostile.utf8.contains(UInt8(ascii: "\n")) {
      let channel = MemoryChannel()
      channel.arrive(Array("\(hostile)\n".utf8))
      channel.hangUp()

      guard await (try? SocketSession(
        over: channel,
        clock: ManualClock(),
        failures: MemoryFailureReporter(),
      ).hello()) ==
        nil
      else {
        Issue.record("a hostile first line was read as a hello: \(hostile.debugDescription)")
        return
      }
    }
  }

  // @use-case:end wire.hello.a-first-line-that-is-not-a-hello-is-refused#unit-tests.hostile-first-lines-are-refused-never-half-read

  // @use-case:wire.hello.a-first-line-that-is-not-a-hello-is-refused#unit-tests.a-refused-connection-reaches-no-configuration-and-launches-nothing
  @Test func `a refused connection reaches no configuration and launches nothing`()
    async throws
  {
    let stage = try DaemonStage()
    let running = stage.start()
    await stage.journal.reached("accept")

    let refused = MemorySession(.hangsUp)
    await stage.acceptor.hand(refused)
    // Its connection is closed once its hello fails, and only after that:
    // anything it could have reached would have been reached by then.
    await refused.closed()
    try #require(await refused.closes == 1)

    #expect(await stage.daemon.attachments.liveCount == 0)
    #expect(await stage.stillRunning().isEmpty)
    await stage.stop(running)
  }
  // @use-case:end wire.hello.a-first-line-that-is-not-a-hello-is-refused#unit-tests.a-refused-connection-reaches-no-configuration-and-launches-nothing
}
