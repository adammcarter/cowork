import CoworkContract
import CoworkDaemon
import CoworkTransport
import Testing
import TestSupport

@Suite(
  "registry.cross-process.malformed-asks-are-refused-without-disconnect",
  .timeLimit(.minutes(1)),
)
struct MalformedAsksAreRefusedWithoutDisconnectTests {
  // @use-case:registry.cross-process.malformed-asks-are-refused-without-disconnect#unit-tests.refuse-then-recover
  @Test(arguments: [
    "not JSON",
    #"{"unknown":{"request":"r"}}"#,
    #"{"status":{"request":"r"}}"#,
    #"{"status":{"request":null,"id":"x"}}"#,
    #"{"status":{"request":"","id":"x"}}"#,
    #"{"status":{"request":"r","id":2}}"#,
    #"{"status":{"request":"r","id":"x","ignored":1}}"#,
    #"{"status":{"request":"r","id":"x"},"tags":{"request":"r","filter":{}}}"#,
    #"{"wait":{"request":"r","id":"x","milliseconds":-1}}"#,
    #"{"wait":{"request":"r","id":"x","milliseconds":9223372036854775807}}"#,
    #"{"wait":{"request":"r","id":"x","milliseconds":1.5}}"#,
    #"{"list":{"request":"r","filter":{"workspace":"x"},"limit":1}}"#,
    #"{"list":{"request":"r","filter":{"state":"invented"},"limit":1}}"#,
    #"{"list":{"request":"r","filter":{},"limit":0}}"#,
    #"{"list":{"request":"r","filter":{},"limit":1,"offset":0}}"#,
    #"{"tags":{"request":"r","filter":{"backend":3}}}"#,
  ]) func `refuse then recover`(_ bad: String) async throws {
    let channel = MemoryChannel()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    let stream = await session.asks()
    let taking = Task<SessionAsk?, Never> { for await ask in stream {
      return ask
    }
    return nil as SessionAsk?
    }
    channel.arrive(Array(bad.utf8) + [10])
    // The refusal is counted before its answer is written, so the answer on
    // the wire is enough to read the count.
    try #require(await channel.until { $0.lines.count == 1 })
    #expect(await session.refusalCount == 1)
    if let line = channel.lines.first {
      if case let .failed(said) = try WireCoder().decode(SessionAnswer.self, from: line).result,
         said.word.text.hasPrefix("frame.")
      {
        // The named result is the assertion.
      } else {
        Issue.record("No named malformed answer")
      }
    }
    let valid = SessionAsk.status(request: "good", id: DaemonStage.id(1).value)
    try channel.arrive(WireCoder().encode(valid) + [10])
    let received = await taking.value
    #expect(try received.map { try WireCoder().encode($0) } == WireCoder().encode(valid))
    await session.close()
  }

  // @use-case:end registry.cross-process.malformed-asks-are-refused-without-disconnect#unit-tests.refuse-then-recover

  // @use-case:registry.cross-process.malformed-asks-are-refused-without-disconnect#unit-tests.invalid-frames-then-partial-ask
  @Test(arguments: [
    false,
    true,
  ]) func `invalid frames then partial ask`(_ tooLarge: Bool) async throws {
    let channel = MemoryChannel()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    let stream = await session.asks()
    let reading = Task<SessionAsk?, Never> { for await ask in stream {
      return ask
    }
    return nil
    }
    channel.arrive(tooLarge ? [UInt8](repeating: 120, count: LineFrames.ceiling + 1) + [10] : [
      255,
      10,
    ])
    try #require(await channel.until { $0.lines.count == 1 })
    #expect(await session.refusalCount == 1)
    let bytes = try WireCoder().encode(SessionAsk.status(
      request: "after",
      id: DaemonStage.id(1).value,
    ))
    for byte in bytes {
      channel.arrive([byte])
    }
    #expect(await session.refusalCount == 1)
    channel.arrive([10])
    if case let .status(request, _) = await reading.value {
      #expect(request == "after")
    } else {
      Issue.record("Valid request after invalid frame was lost")
    }
    await session.close()
  }

  // @use-case:end registry.cross-process.malformed-asks-are-refused-without-disconnect#unit-tests.invalid-frames-then-partial-ask

  // @use-case:registry.cross-process.malformed-asks-are-refused-without-disconnect#unit-tests.optional-filters
  @Test(arguments: [
    #"{"list":{"request":"r","limit":1}}"#,
    #"{"list":{"request":"r","filter":null,"limit":1}}"#,
  ])
  func `optional filters`(_ line: String) throws {
    let ask = try WireCoder().decode(SessionAsk.self, from: line)
    if case let .list(_, filter, _, _, _) = ask {
      #expect(filter.backend == nil)
    } else {
      Issue.record("Missing unrestricted list request")
    }
  }
  // @use-case:end registry.cross-process.malformed-asks-are-refused-without-disconnect#unit-tests.optional-filters
}
