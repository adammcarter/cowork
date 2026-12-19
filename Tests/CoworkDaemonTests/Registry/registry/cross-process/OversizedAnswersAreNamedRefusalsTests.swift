import CoworkContract
import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("registry.cross-process.oversized-answers-are-named-refusals", .timeLimit(.minutes(1)))
struct OversizedAnswersAreNamedRefusalsTests {
  // @use-case:registry.cross-process.oversized-answers-are-named-refusals#unit-tests.large-results
  @Test(arguments: [
    0,
    1,
  ]) func `large results`(_ kind: Int) async throws {
    let text = String(repeating: "x", count: LineFrames.ceiling)
    let record = Record(
      id: DaemonStage.id(1),
      backend: "c",
      intent: text,
      origin: Origin(session: "s"),
      startedAt: Date(),
    )
    let results: [RegistryResult] = [
      .status(record),
      .listed(token: "token", records: [record], nextOffset: nil, refusals: []),
    ]
    let channel = MemoryChannel()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    try await session.reply(SessionAnswer(request: "large", result: results[kind]))
    try await session.reply(SessionAnswer(
      request: "small",
      result: .failed(LedgerFailure.invalidID.said),
    ))
    #expect(channel.lines.count == 2)
    if let line = channel.lines.first {
      let answer = try WireCoder().decode(SessionAnswer.self, from: line)
      #expect(answer.request == "large")
      if case let .failed(said) = answer.result, said.word == .fault("answer.too_large") {
        // The named result is the assertion.
      } else {
        Issue.record("Missing answer-too-large refusal")
      }
    }
    #expect(channel.pushed.count < 1024)
    await session.close()
  }

  // @use-case:end registry.cross-process.oversized-answers-are-named-refusals#unit-tests.large-results

  // @use-case:registry.cross-process.oversized-answers-are-named-refusals#unit-tests.concurrent-oversized-responses
  @Test(.soak) func `concurrent oversized responses`() async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0 ..< 12 {
        group.addTask { try await `large results`(index % 2) }
      }
      try await group.waitForAll()
    }
  }

  // @use-case:end registry.cross-process.oversized-answers-are-named-refusals#unit-tests.concurrent-oversized-responses

  // @use-case:registry.cross-process.oversized-answers-are-named-refusals#unit-tests.exact-ceiling
  @Test(arguments: [
    -1,
    0,
    1,
  ]) func `exact ceiling`(_ difference: Int) async throws {
    let empty = SessionAnswer(request: "r", result: .status(sized("")))
    let overhead = try JSONEncoder().encode(empty).count
    let text = String(repeating: "x", count: LineFrames.ceiling - overhead + difference)
    let answer = SessionAnswer(request: "r", result: .status(sized(text)))
    let channel = MemoryChannel()
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    try await session.reply(answer)
    #expect(channel.lines.count == 1)
    if let line = channel.lines.first {
      let received = try WireCoder().decode(SessionAnswer.self, from: line)
      if difference <= 0 {
        #expect(line.utf8.count == LineFrames.ceiling + difference)
        if case let .status(record) = received.result {
          #expect(record.intent == text)
        } else {
          Issue.record("A frameable result was changed")
        }
      } else {
        if case let .failed(said) = received.result, said.word == .fault("answer.too_large") {
          // The named result is the assertion.
        } else {
          Issue.record("Oversized frame accepted")
        }
      }
    }
    await session.close()
  }
  // @use-case:end registry.cross-process.oversized-answers-are-named-refusals#unit-tests.exact-ceiling
}

private extension OversizedAnswersAreNamedRefusalsTests {
  /// A status answer whose size grows one byte with each character of `intent`.
  func sized(_ intent: String) -> Record {
    Record(
      id: DaemonStage.id(1),
      backend: "c",
      intent: intent,
      origin: Origin(session: "s"),
      startedAt: Date(timeIntervalSince1970: 1_700_000_000),
    )
  }
}
