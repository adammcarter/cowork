//: @use-case:wire.connections.a_peer_that_vanishes_mid_write_is_one_senders_error
import Darwin
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Writing to a socket whose far end has gone raises SIGPIPE by default, and
/// the default disposition kills the process. A session that quit must never
/// kill a daemon serving six others, so this is an error to that one sender and
/// nothing at all to anybody else.
@Suite("wire.connections.a_peer_that_vanishes_mid_write_is_one_senders_error")
struct APeerThatVanishesMidWriteIsOneSendersErrorTests {
  @Test func `writing to a far end that has gone fails by name rather than by signal`()
    async
  {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, owning: true)
    pair.disown(pair.mine)
    pair.theyHangUp()

    let fault = await fault(
      writing: Array(repeating: UInt8(ascii: "x"), count: 1 << 20),
      to: channel,
    )

    #expect(fault != nil, "the sender is told")
    #expect(fault == .theFarEndHasGone, "by name, and this process is still running to be told in")
  }

  @Test func `another connection open at the same time goes on carrying messages`()
    async throws
  {
    let dead = SocketPair()
    let alive = SocketPair()
    let gone = DescriptorChannel(descriptor: dead.mine, owning: true)
    dead.disown(dead.mine)
    dead.theyHangUp()

    _ = await fault(writing: Array(repeating: UInt8(ascii: "x"), count: 1 << 20), to: gone)
    try await ConnectionWire(over: DescriptorChannel(descriptor: alive.mine))
      .send(Array("unaffected".utf8))

    #expect(alive.everythingWaiting(on: alive.theirs) == Array("unaffected\n".utf8))
  }

  @Test func `several senders on the dead connection are each told`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, owning: true)
    pair.disown(pair.mine)
    pair.theyHangUp()

    let told = await withTaskGroup(of: Bool.self) { senders in
      for _ in 1 ... 5 {
        senders.addTask {
          await fault(writing: Array(repeating: UInt8(ascii: "y"), count: 1 << 20), to: channel)
            != nil
        }
      }
      return await senders.reduce(into: 0) { $0 += $1 ? 1 : 0 }
    }

    #expect(told == 5)
  }

  @Test func `a far end that goes mid-message is that sender's error`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, owning: true)
    pair.disown(pair.mine)
    let wire = ConnectionWire(over: channel)

    // Nobody is reading the far end, so a message far larger than any socket
    // buffer is still in flight when the session goes.
    let sending = Task { try await wire.send(Array(repeating: UInt8(ascii: "z"), count: 8 << 20)) }
    #expect(await eventually {
      var byte: UInt8 = 0
      return recv(pair.theirs, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 1
    })
    pair.theyHangUp()

    #expect(await sending.result.fault == .theFarEndHasGone, "and never a signal")
  }
}

// MARK: - Helpers

private extension APeerThatVanishesMidWriteIsOneSendersErrorTests {
  func fault(writing message: [UInt8], to channel: any ByteChannel) async -> WireFault? {
    do {
      try await ConnectionWire(over: channel).send(message)
      return nil
    } catch {
      return error
    }
  }
}

private extension Result<Void, any Error> {
  /// What the sender was told, by name.
  var fault: WireFault? {
    guard case let .failure(error) = self else { return nil }
    return error as? WireFault
  }
}

//: @use-case:end wire.connections.a_peer_that_vanishes_mid_write_is_one_senders_error
