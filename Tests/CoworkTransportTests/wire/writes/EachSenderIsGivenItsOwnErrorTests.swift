import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A connection carries many senders, and one of them learning about another's
/// dead pipe tells it nothing true about its own message.
@Suite("wire.writes.each-sender-is-given-its-own-error")
struct EachSenderIsGivenItsOwnErrorTests {
  // @use-case:wire.writes.each-sender-is-given-its-own-error#unit-tests.only-the-failing-sender-is-given-the-fault
  @Test func `only the failing sender is given the fault`() async throws {
    let channel = MemoryChannel()
    let wire = ConnectionWire(over: channel)

    try await wire.send(Array("first".utf8))
    channel.fail(with: .theFarEndHasGone)
    let second = await fault(of: wire, sending: "second")
    let third = await fault(of: wire, sending: "third")

    #expect(second == .theFarEndHasGone, "the one that failed is told, by name")
    #expect(third == nil, "and the one after it is not")
    #expect(channel.lines == ["first", "third"], "nor is the one before")
  }

  // @use-case:end wire.writes.each-sender-is-given-its-own-error#unit-tests.only-the-failing-sender-is-given-the-fault

  // @use-case:wire.writes.each-sender-is-given-its-own-error#unit-tests.a-failure-for-one-sender-does-not-stop-the-messages-claimed-after-it
  @Test func `a failure for one sender does not stop the messages claimed after it`()
    async throws
  {
    let channel = MemoryChannel()
    let wire = ConnectionWire(over: channel)

    channel.fail(with: .theKernelRefused("no such device"))
    _ = await fault(of: wire, sending: "lost")
    for said in ["one", "two", "three"] {
      try await wire.send(Array(said.utf8))
    }

    #expect(channel.lines == ["one", "two", "three"])
  }

  // @use-case:end wire.writes.each-sender-is-given-its-own-error#unit-tests.a-failure-for-one-sender-does-not-stop-the-messages-claimed-after-it

  // @use-case:wire.writes.each-sender-is-given-its-own-error#unit-tests.when-every-sender-fails-every-sender-is-told
  @Test func `when every sender fails, every sender is told`() async {
    let channel = MemoryChannel()
    let wire = ConnectionWire(over: channel)
    for _ in 1 ... 5 {
      channel.fail(with: .theFarEndHasGone)
    }

    var faults: [WireFault?] = []
    for number in 1 ... 5 {
      await faults.append(fault(of: wire, sending: "\(number)"))
    }

    #expect(faults == Array(repeating: .theFarEndHasGone, count: 5))
    #expect(channel.pushed.isEmpty)
  }

  // @use-case:end wire.writes.each-sender-is-given-its-own-error#unit-tests.when-every-sender-fails-every-sender-is-told

  // @use-case:wire.writes.each-sender-is-given-its-own-error#unit-tests.a-send-on-a-wire-that-was-already-let-go-is-refused-by-name
  @Test func `a send on a wire that was already let go is refused by name`() async {
    let channel = MemoryChannel()
    let wire = ConnectionWire(over: channel)
    await channel.letGo()

    #expect(await fault(of: wire, sending: "too late") == .theWireHasBeenLetGo)
  }

  // @use-case:end wire.writes.each-sender-is-given-its-own-error#unit-tests.a-send-on-a-wire-that-was-already-let-go-is-refused-by-name

  // @use-case:wire.writes.each-sender-is-given-its-own-error#unit-tests.with-many-senders-at-once-exactly-the-faulted-ones-are-told
  @Test func `with many senders at once, exactly the faulted ones are told`() async {
    let channel = MemoryChannel()
    let wire = ConnectionWire(over: channel)
    for _ in 1 ... 4 {
      channel.fail(with: .theFarEndHasGone)
    }

    let told = await withTaskGroup(of: Bool.self) { senders in
      for number in 1 ... 12 {
        senders.addTask { await fault(of: wire, sending: "\(number)") != nil }
      }
      return await senders.reduce(into: 0) { $0 += $1 ? 1 : 0 }
    }

    #expect(told == 4, "four faults queued, four senders told, and nobody else")
    #expect(channel.lines.count == 8)
  }
  // @use-case:end wire.writes.each-sender-is-given-its-own-error#unit-tests.with-many-senders-at-once-exactly-the-faulted-ones-are-told
}

// MARK: - Helpers

private extension EachSenderIsGivenItsOwnErrorTests {
  /// What this one sender was told, and nothing about anybody else's.
  func fault(of wire: ConnectionWire, sending message: String) async -> WireFault? {
    do {
      try await wire.send(Array(message.utf8))
      return nil
    } catch {
      return error
    }
  }
}
