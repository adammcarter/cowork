import CoworkDaemon
import CoworkRecords
import CoworkRegistry
import CoworkTransport
import Foundation
import Testing
import TestSupport

@Suite("registry.cross-process.answers-cross-the-existing-wire", .timeLimit(.minutes(1)))
struct AnswersCrossTheExistingWireTests {
  // @use-case:registry.cross-process.answers-cross-the-existing-wire#unit-tests.requests-and-replies
  @Test func `requests and replies`() async throws {
    let coder = WireCoder()
    let channel = MemoryChannel(room: .atMost(3))
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    let requests: [SessionAsk] = [
      .status(request: "s", id: "missing"),
      .wait(request: "w", id: "missing", milliseconds: 0),
      .list(request: "l", filter: LedgerFilter(), token: nil, offset: nil, limit: 1),
      .tags(request: "t", filter: LedgerFilter(tag: "\n\0🦉")),
    ]
    let stream = await session.asks()
    for request in requests {
      try channel.arrive(coder.encode(request) + [10])
    }
    channel.hangUp()
    var received = 0
    for await request in stream {
      #expect(try coder.encode(request) == coder.encode(requests[received]))
      received += 1
    }
    #expect(received == requests.count)
    let output = MemoryChannel(room: .atMost(3))
    let replies = SocketSession(
      over: output,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    let names = ["s", "w", "l", "t"]
    for request in names {
      try await replies.reply(SessionAnswer(
        request: request,
        result: .failed(LedgerFailure.invalidID.said),
      ))
    }
    #expect(output.lines.count == 4)
    for (index, line) in output.lines.enumerated() {
      let answer = try coder.decode(SessionAnswer.self, from: line)
      #expect(answer.request == names[index])
    }
    await session.close()
    await replies.close()
  }

  // @use-case:end registry.cross-process.answers-cross-the-existing-wire#unit-tests.requests-and-replies

  // @use-case:registry.cross-process.answers-cross-the-existing-wire#unit-tests.typed-success-and-refusal-answers
  @Test func `typed success and refusal answers`() async throws {
    let channel = MemoryChannel(room: .atMost(3))
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    #expect(channel.lines.isEmpty)
    let record = WaitStage.record(DaemonStage.id(1))
    let ending = Ending(state: .succeeded, at: Date(timeIntervalSince1970: 1))
    let results: [RegistryResult] = [
      .status(record),
      .listed(
        token: "snapshot",
        records: [record],
        nextOffset: 1,
        refusals: [RecordStoreFailure.unreadable(nil, "damage").said],
      ),
      .tags([LedgerTag(value: "\n\0🦉", workers: 2)], refusals: []),
      .waited(.ended(ending)),
      .waited(.boundElapsed(after: .milliseconds(5), waitsRunOut: 2)),
      .waited(.askedItsCaller(Question(number: 1, text: "\n\0🦉"))),
      .waited(.noSuchDispatch(record.id)),
      .waited(.recordUnreadable(.unreadable(record.id, "damage"))),
      .waited(.settlementFault(.completion(.unwritable(record.id, "full")))),
      .waited(.badBound(.seconds(-1))),
      .waited(.gaveUp),
      .failed(LedgerFailure.storage(.unreadable(nil, "root")).said),
      .failed(DaemonRefusal.cursorInvalid("").said),
      .failed(DaemonRefusal.requestMalformed("shape").said),
      .failed(DaemonRefusal.answerTooLarge.said),
    ]
    for (index, result) in results.enumerated() {
      try await session.reply(SessionAnswer(request: "\(index)", result: result))
    }
    #expect(channel.lines.count == results.count)
    for (index, line) in channel.lines.enumerated() {
      let received = try WireCoder().decode(SessionAnswer.self, from: line)
      #expect(received.request == "\(index)")
      #expect(try WireCoder().encode(received.result) == WireCoder().encode(results[index]))
    }
    await session.close()
  }

  // @use-case:end registry.cross-process.answers-cross-the-existing-wire#unit-tests.typed-success-and-refusal-answers

  // @use-case:registry.cross-process.answers-cross-the-existing-wire#unit-tests.deadline-ends-stalled-reply
  @Test func `deadline ends stalled reply`() async throws {
    let channel = MemoryChannel(room: .none)
    let clock = ManualClock()
    let session = SocketSession(over: channel, clock: clock, writeDeadline: .seconds(1))
    async let refused = replyIsRefused(on: session)
    // The reply is stuck waiting for room, and its deadline is set.
    try #require(await channel.until { $0.waitedForRoom > 0 })
    await clock.parked(atLeast: 1)
    clock.advance(by: .seconds(1))
    #expect(await refused)
    #expect(channel.lines.isEmpty)
    await session.close()
  }

  // @use-case:end registry.cross-process.answers-cross-the-existing-wire#unit-tests.deadline-ends-stalled-reply

  // @use-case:registry.cross-process.answers-cross-the-existing-wire#unit-tests.concurrent-replies-stay-whole
  @Test(.soak) func `concurrent replies stay whole`() async {
    await withTaskGroup(of: Void.self) { group in
      for _ in 0 ..< 20 {
        group.addTask {
          let channel = MemoryChannel(room: .atMost(3))
          let session = SocketSession(
            over: channel,
            clock: ManualClock(),
            failures: MemoryFailureReporter(),
          )
          await withTaskGroup(of: Void.self) { replies in
            for index in 0 ..< 50 {
              replies.addTask {
                do { try await session.reply(SessionAnswer(
                  request: "\(index)",
                  result: .failed(LedgerFailure.invalidID.said),
                )) } catch { Issue.record("Concurrent reply failed: \(error)") }
              }
            }
          }
          #expect(channel.lines.count == 50)
          let requests = channel.lines.compactMap { try? WireCoder().decode(
            SessionAnswer.self,
            from: $0,
          ).request }
          #expect(Set(requests).count == 50)
          await session.close()
        }
      }
    }
  }

  // @use-case:end registry.cross-process.answers-cross-the-existing-wire#unit-tests.concurrent-replies-stay-whole

  // @use-case:registry.cross-process.answers-cross-the-existing-wire#unit-tests.failed-delivery-is-thrown
  @Test func `failed delivery is thrown`() async {
    let channel = MemoryChannel()
    channel.fail(with: .theWireHasBeenLetGo)
    let session = SocketSession(
      over: channel,
      clock: ManualClock(),
      failures: MemoryFailureReporter(),
    )
    await #expect(throws: WireFault.self) {
      try await session.reply(SessionAnswer(
        request: "a",
        result: .failed(LedgerFailure.invalidID.said),
      ))
    }
    #expect(channel.lines.isEmpty)
    await session.close()
  }
  // @use-case:end registry.cross-process.answers-cross-the-existing-wire#unit-tests.failed-delivery-is-thrown
}

private extension AnswersCrossTheExistingWireTests {
  /// Sends one answer and says whether the wire refused it.
  func replyIsRefused(on session: SocketSession) async -> Bool {
    do {
      try await session.reply(SessionAnswer(
        request: "r",
        result: .failed(LedgerFailure.invalidID.said),
      ))
      return false
    } catch {
      return true
    }
  }
}
