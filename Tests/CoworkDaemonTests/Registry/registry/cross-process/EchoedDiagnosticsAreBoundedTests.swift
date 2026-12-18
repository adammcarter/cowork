import CoworkDaemon
import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("registry.cross-process.echoed-diagnostics-are-bounded", .timeLimit(.minutes(1)))
struct EchoedDiagnosticsAreBoundedTests {
  // @use-case:registry.cross-process.echoed-diagnostics-are-bounded#unit-tests.scalar-safe-refusals
  @Test(arguments: [
    "x",
    "🦉",
    "e\u{301}",
    "\n\0",
  ]) func `scalar safe refusals`(_ unit: String) async throws {
    let hostile = String(repeating: unit, count: 10000)
    do {
      _ = try WireCoder().decode(SessionAsk.self, from: hostile)
      Issue.record("Hostile line accepted")
    } catch let failure {
      if case let .notSomethingCoworkSays(retained) = failure {
        #expect(retained.utf8.count <= 256)
        #expect(retained.hasSuffix("…[truncated]"))
        #expect(String(bytes: Array(retained.utf8), encoding: .utf8) == retained)
      } else {
        Issue.record("Wrong named refusal")
      }
    }
    let channel = MemoryChannel()
    let reporter = MemoryFailureReporter()
    let session = SocketSession(over: channel, clock: ManualClock(), failures: reporter)
    _ = await session.asks()
    let raw = try JSONSerialization.data(withJSONObject: ["status": [
      "request": hostile,
      "id": "x",
    ]])
    channel.arrive(Array(raw) + [10])
    try #require(await channel.until { $0.lines.count == 1 })
    #expect(await session.refusalCount == 1)
    if case let .notSomethingCoworkSays(retained) = await session.lastRefusal {
      #expect(retained.utf8.count <= 256)
      let bound = HostileScalars.escaping(retained).utf8.count + 128
      let reported = await reporter.lines
      #expect(reported.allSatisfy { $0.utf8.count <= bound }, "\(reported.map(\.utf8.count))")
    } else {
      Issue.record("Missing retained refusal")
    }
    if let line = channel.lines.first {
      let answer = try WireCoder().decode(SessionAnswer.self, from: line)
      #expect(answer.request.utf8.count <= 256)
      if case let .failed(said) = answer.result {
        #expect(said.word == .refused("frame.not_cowork"))
      } else {
        Issue.record("Missing malformed reply")
      }
      let reported = await reporter.lines
      #expect(reported.count == 1)
      #expect(reported.allSatisfy { !$0.contains("\n") })
    }
    await session.close()
  }

  // @use-case:end registry.cross-process.echoed-diagnostics-are-bounded#unit-tests.scalar-safe-refusals

  // @use-case:registry.cross-process.echoed-diagnostics-are-bounded#unit-tests.exact-excerpt-boundary
  @Test(arguments: [0, 255, 256, 257]) func `exact excerpt boundary`(_ count: Int) {
    do {
      _ = try WireCoder().decode(SessionAsk.self, from: String(repeating: "x", count: count))
      Issue.record("Invalid line accepted")
    } catch let failure {
      if case let .notSomethingCoworkSays(excerpt) = failure {
        #expect(excerpt.utf8.count == min(count, 256))
        #expect(excerpt.hasSuffix("…[truncated]") == (count > 256))
      } else {
        Issue.record("Wrong refusal")
      }
    }
  }

  // @use-case:end registry.cross-process.echoed-diagnostics-are-bounded#unit-tests.exact-excerpt-boundary

  // @use-case:registry.cross-process.echoed-diagnostics-are-bounded#unit-tests.storage-diagnostics-are-excerpts
  @Test func `storage diagnostics are excerpts`() async throws {
    let hostile = String(repeating: "🦉", count: 1000)
    let failure = RecordStoreFailure.unreadable(DaemonStage.id(1), hostile)
    let results: [RegistryResult] = [
      .waited(.recordUnreadable(failure)),
      .waited(.settlementFault(.completion(failure))),
    ]
    let said: [RegistryResult] = [
      .failed(LedgerFailure.storage(failure).said),
      .listed(token: "token", records: [], nextOffset: nil, refusals: [failure.said]),
      .tags([], refusals: [failure.said]),
    ]
    let channel = MemoryChannel()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    for result in results + said {
      try await session.reply(SessionAnswer(request: "r", result: result))
    }
    #expect(channel.lines.count == results.count + said.count)
    for line in channel.lines.prefix(results.count) {
      let answer = try WireCoder().decode(SessionAnswer.self, from: line)
      let message = try #require(storageMessage(answer.result))
      #expect(message.utf8.count <= 256)
      #expect(message.hasSuffix("…[truncated]"))
    }
    #expect(channel.lines.dropFirst(results.count).allSatisfy { !$0.contains("🦉") })
    let record = Record(
      id: DaemonStage.id(1),
      backend: "c",
      intent: hostile,
      origin: Origin(session: "s"),
      startedAt: Date(),
      settlementFault: hostile,
    )
    try await session.reply(SessionAnswer(request: "data", result: .status(record)))
    let line = try #require(channel.lines.last)
    if case let .status(actual) = try WireCoder().decode(SessionAnswer.self, from: line).result {
      #expect(actual == record)
    } else {
      Issue.record("Persisted fields were altered")
    }
    await session.close()
  }

  // @use-case:end registry.cross-process.echoed-diagnostics-are-bounded#unit-tests.storage-diagnostics-are-excerpts

  // @use-case:registry.cross-process.echoed-diagnostics-are-bounded#unit-tests.repeated-refusals-stay-small
  @Test(.soak) func `repeated refusals stay small`() async {
    let channel = MemoryChannel()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    _ = await session.asks()
    for _ in 0 ..< 1000 {
      channel.arrive(Array(String(repeating: "bad", count: 1000).utf8) + [10])
    }
    #expect(await channel.until { $0.lines.count == 1000 })
    #expect(await session.refusalCount == 1000)
    #expect(channel.lines.allSatisfy { $0.utf8.count < 1024 })
    await session.close()
  }
  // @use-case:end registry.cross-process.echoed-diagnostics-are-bounded#unit-tests.repeated-refusals-stay-small
}

private extension EchoedDiagnosticsAreBoundedTests {
  func storageMessage(_ result: RegistryResult) -> String? {
    let failure: RecordStoreFailure? = switch result {
    case let .waited(.recordUnreadable(value)),
         let .waited(.settlementFault(.completion(value))): value
    default: nil
    }
    if case let .unreadable(_, message) = failure {
      return message
    }
    return nil
  }
}
