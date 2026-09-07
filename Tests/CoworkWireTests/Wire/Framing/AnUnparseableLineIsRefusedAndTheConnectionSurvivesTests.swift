//: @use-case:wire.framing.an_unparseable_line_is_refused_and_the_connection_survives
import CoworkRecords
import CoworkWorkers
import Testing
import TestSupport
@testable import CoworkWire

/// Refusing a LINE is never refusing the CONNECTION. A session that sends one
/// bad message still has an hour-long worker running, and taking its cowork
/// away over a stray byte would cost it that worker.
@Suite("wire.framing.an_unparseable_line_is_refused_and_the_connection_survives")
struct AnUnparseableLineIsRefusedAndTheConnectionSurvivesTests {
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

  @Test func `the refusal names what could not be read`() {
    guard case let .notSomethingCoworkSays(said) = refusal(of: "not json") else {
      Issue.record("an unreadable line must be refused by name")
      return
    }
    #expect(said.contains("not json"))
  }

  @Test func `hostile lines are refused rather than half-read`() {
    for hostile in Hostile.strings {
      guard (try? WireCoder().decode(SessionAsk.self, from: hostile)) == nil else {
        Issue.record("hostile line read as an ask: \(hostile.debugDescription)")
        return
      }
    }
  }

  @Test func `a valid ask on the same connection after several bad lines is delivered`()
    async throws
  {
    let channel = MemoryChannel()
    let session = SocketSession(over: channel)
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

//: @use-case:end wire.framing.an_unparseable_line_is_refused_and_the_connection_survives
