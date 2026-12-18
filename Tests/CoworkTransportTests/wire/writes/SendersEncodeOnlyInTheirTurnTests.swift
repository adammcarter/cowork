import Testing
import TestSupport
@testable import CoworkTransport

@Suite("wire.writes.senders-encode-only-in-their-turn", .timeLimit(.minutes(1)))
struct SendersEncodeOnlyInTheirTurnTests {
  // @use-case:wire.writes.senders-encode-only-in-their-turn#unit-tests.waiting-senders-do-not-encode-frames
  @Test func `waiting senders do not encode frames`() async {
    let channel = MemoryChannel(room: .none)
    let watcher = MockCountWatcher()
    let turns = WriteTurns(watching: watcher)
    let wire = ConnectionWire(over: channel, through: turns, outboundBudget: 8)
    let encoded = Observed<Bool>()
    let first = Task { try? await wire.send([
      65,
    ]) }
    #expect(await channel.until { $0.waitedForRoom > 0 })
    let second = Task {
      try? await wire.send {
        await encoded.put(true)
        return [
          66,
        ]
      }
    }
    #expect(await watcher.until(WriteTurns.waitingKey, is: 1))
    #expect(await encoded.value == nil)
    channel.makeRoom()
    await first.value
    await second.value
    #expect(channel.lines == [
      "A",
      "B",
    ])
  }

  // @use-case:end wire.writes.senders-encode-only-in-their-turn#unit-tests.waiting-senders-do-not-encode-frames

  // @use-case:wire.writes.senders-encode-only-in-their-turn#unit-tests.one-payload-obeys-the-configured-outbound-budget
  @Test(arguments: [
    0,
    1,
    7,
    8,
    9,
  ])
  func `one payload obeys the configured outbound budget`(_ count: Int) async {
    let channel = MemoryChannel()
    let wire = ConnectionWire(over: channel, outboundBudget: 8)
    do {
      try await wire.send { Array(repeating: 65, count: count) }
      #expect(count <= 8)
      #expect(channel.pushed.count == count + 1)
    } catch {
      #expect(count == 9)
      #expect(error == .outboundBudgetExceeded(bytes: count, limit: 8))
      #expect(channel.pushed.isEmpty)
    }
  }

  // @use-case:end wire.writes.senders-encode-only-in-their-turn#unit-tests.one-payload-obeys-the-configured-outbound-budget

  // @use-case:wire.writes.senders-encode-only-in-their-turn#unit-tests.cancelled-parked-senders-leave-without-encoding
  @Test func `cancelled parked senders leave without encoding`() async {
    let channel = MemoryChannel(room: .none)
    let watcher = MockCountWatcher()
    let turns = WriteTurns(watching: watcher)
    let wire = ConnectionWire(over: channel, through: turns)
    let encoded = Observed<Bool>()
    let first = Task { try? await wire.send([
      65,
    ]) }
    #expect(await channel.until { $0.waitedForRoom > 0 })
    let second = Task {
      try? await wire.send {
        await encoded.put(true)
        return [
          66,
        ]
      }
    }
    #expect(await watcher.until(WriteTurns.waitingKey, is: 1))
    second.cancel()
    await second.value
    #expect(await turns.waitingCount == 0)
    #expect(await encoded.value == nil)
    channel.makeRoom()
    await first.value
    #expect(channel.lines == [
      "A",
    ])
  }

  // @use-case:end wire.writes.senders-encode-only-in-their-turn#unit-tests.cancelled-parked-senders-leave-without-encoding

  // @use-case:wire.writes.senders-encode-only-in-their-turn#unit-tests.a-hundred-parked-senders-retain-no-encoded-payloads
  @Test(.soak) func `a hundred parked senders retain no encoded payloads`() async {
    let channel = MemoryChannel(room: .none)
    let watcher = MockCountWatcher()
    let turns = WriteTurns(watching: watcher)
    let wire = ConnectionWire(over: channel, through: turns)
    let encoded = Observed<Bool>()
    let first = Task { try? await wire.send([
      65,
    ]) }
    #expect(await channel.until { $0.waitedForRoom > 0 })
    let parked = (0 ..< 100).map { _ in
      Task {
        try? await wire.send {
          await encoded.put(true)
          return Array(repeating: 66, count: 1024 * 1024)
        }
      }
    }
    #expect(await watcher.until(WriteTurns.waitingKey, is: 100))
    #expect(await encoded.value == nil)
    for task in parked {
      task.cancel()
    }
    for task in parked {
      await task.value
    }
    #expect(await encoded.value == nil)
    await channel.letGo()
    await first.value
  }
  // @use-case:end wire.writes.senders-encode-only-in-their-turn#unit-tests.a-hundred-parked-senders-retain-no-encoded-payloads
}
