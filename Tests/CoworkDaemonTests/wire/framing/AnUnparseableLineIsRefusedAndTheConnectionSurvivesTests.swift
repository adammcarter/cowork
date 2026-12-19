import CoworkContract
import CoworkRecords
import CoworkWorkers
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Refusing a LINE is never refusing the CONNECTION. A session that sends one
/// bad message still has an hour-long worker running, and taking its cowork
/// away over a stray byte would cost it that worker.
@Suite(
  "wire.framing.an-unparseable-line-is-refused-and-the-connection-survives",
  .timeLimit(.minutes(1)),
)
struct AnUnparseableLineIsRefusedAndTheConnectionSurvivesTests {
  // @use-case:wire.framing.an-unparseable-line-is-refused-and-the-connection-survives#unit-tests.a-line-that-is-not-something-cowork-says-is-refused-by-name
  @Test(arguments: [
    ("text that is not JSON at all", "not json"),
    ("JSON that is not an ask", "{\"quite\":\"wrong\"}"),
    ("an ask naming no kind", "{}"),
    ("an ask naming a kind nobody knows", "{\"vanish\":{}}"),
    ("a bare number", "7"),
    ("an array where an object belongs", "[1,2,3]"),
  ]) func `a line that is not something cowork says is refused by name`(
    _ what: String, line: String,
  ) throws {
    #expect(throws: FramingRefusal.self, "\(what)") {
      try WireCoder().decode(SessionAsk.self, from: line)
    }
  }

  // @use-case:end wire.framing.an-unparseable-line-is-refused-and-the-connection-survives#unit-tests.a-line-that-is-not-something-cowork-says-is-refused-by-name

  // @use-case:wire.framing.an-unparseable-line-is-refused-and-the-connection-survives#unit-tests.the-refusal-names-what-could-not-be-read
  @Test func `the refusal names what could not be read`() {
    guard case let .notSomethingCoworkSays(said) = refusal(of: "not json") else {
      Issue.record("an unreadable line must be refused by name")
      return
    }
    #expect(said.contains("not json"))
  }

  // @use-case:end wire.framing.an-unparseable-line-is-refused-and-the-connection-survives#unit-tests.the-refusal-names-what-could-not-be-read

  // @use-case:wire.framing.an-unparseable-line-is-refused-and-the-connection-survives#unit-tests.hostile-lines-are-refused-rather-than-half-read
  @Test func `hostile lines are refused rather than half-read`() {
    for hostile in Hostile.strings {
      guard (try? WireCoder().decode(SessionAsk.self, from: hostile)) == nil else {
        Issue.record("hostile line read as an ask: \(hostile.debugDescription)")
        return
      }
    }
  }

  // @use-case:end wire.framing.an-unparseable-line-is-refused-and-the-connection-survives#unit-tests.hostile-lines-are-refused-rather-than-half-read

  // @use-case:wire.framing.an-unparseable-line-is-refused-and-the-connection-survives#unit-tests.a-valid-ask-on-the-same-connection-after-several-bad-lines-is-delivered
  @Test func `a valid ask on the same connection after several bad lines is delivered`()
    async throws
  {
    let channel = MemoryChannel()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    let good = try WireCoder().encode(SessionAsk.cancel(DaemonStage.id(1)))

    channel.arrive(Array("rubbish\nmore rubbish\n{\n".utf8))
    channel.arrive(good + [UInt8(ascii: "\n")])
    channel.hangUp()

    var delivered: [SessionAsk] = []
    for await ask in await session.asks() {
      delivered.append(ask)
    }
    #expect(delivered.count == 1, "the bad lines reached no handler and cost nothing")
    #expect(await session.refusalCount == 3, "each bad line refused by name")
    #expect(await session.lastRefusal != nil)
  }

  // @use-case:end wire.framing.an-unparseable-line-is-refused-and-the-connection-survives#unit-tests.a-valid-ask-on-the-same-connection-after-several-bad-lines-is-delivered

  // @use-case:wire.framing.an-unparseable-line-is-refused-and-the-connection-survives#unit-tests.eof-drains-queued-asks-after-releasing-a-blocked-refusal
  @Test(arguments: [
    0,
    1,
    3,
  ]) func `EOF drains queued asks after releasing a blocked refusal`(_ count: Int) async throws {
    let channel = MemoryChannel(room: .none)
    let watcher = MockCountWatcher()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      watching: watcher,
      failures: MemoryFailureReporter(),
    )
    let asks = await session.asks()
    channel.arrive(Array("rubbish\n".utf8))
    #expect(await channel.until { $0.waitedForRoom > 0 })

    let expected = (1 ..< (count + 1)).map { SessionAsk.cancel(DaemonStage.id($0)) }
    for ask in expected {
      try channel.arrive(WireCoder().encode(ask) + [UInt8(ascii: "\n")])
    }
    channel.arrive(Array("unfinished".utf8))
    #expect(await watcher.until(SocketSession.heldKey, is: count))
    channel.hangUp()

    var delivered: [SessionAsk] = []
    for await ask in asks {
      delivered.append(ask)
    }
    let ids = delivered.compactMap { ask in
      guard case let .cancel(id) = ask else { return nil as String? }
      return id.value
    }
    #expect(delivered.count == count)
    #expect(
      ids == (1 ..< (count + 1)).map { DaemonStage.id($0).value },
      "every queued ask survives EOF in order",
    )
    #expect(await session.refusalCount == 1)
    #expect(await session.pendingFrameCount == 0)
    #expect(channel.releases == 1, "EOF releases the blocked write")
  }
  // @use-case:end wire.framing.an-unparseable-line-is-refused-and-the-connection-survives#unit-tests.eof-drains-queued-asks-after-releasing-a-blocked-refusal
}

// MARK: - Helpers

private extension AnUnparseableLineIsRefusedAndTheConnectionSurvivesTests {
  func refusal(of line: String) -> FramingRefusal? {
    do {
      _ = try WireCoder().decode(SessionAsk.self, from: line)
      return nil
    } catch {
      return error
    }
  }
}
