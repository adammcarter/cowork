import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Against a REAL socket, because the defect this transport exists to prevent
/// lives in the kernel's short writes: a socket buffer is a few kilobytes and a
/// reply is not, so every one of these messages is taken in dozens of pieces.
/// A fake that takes four bytes at a time proves the arithmetic; only the kernel
/// proves the arithmetic was about the right thing.
///
/// Every message here is under `LineFrames.ceiling`, which is what a message may
/// be at all — three megabytes is hundreds of times any socket buffer and still
/// a legal message.
@Suite("wire.stress.a-reply-larger-than-any-buffer-arrives-byte-identical", .timeLimit(.minutes(1)))
struct AReplyLargerThanAnyBufferArrivesByteIdenticalTests {
  // @use-case:wire.stress.a-reply-larger-than-any-buffer-arrives-byte-identical#unit-tests.three-megabytes-arrive-as-one-message-byte-identical
  @Test(.soak) func `three megabytes arrive as one message, byte-identical`() async throws {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine)
    let wire = ConnectionWire(over: channel)
    let sent = Self.reply(of: 3 * 1024 * 1024)
    let listening = WholeLines(on: pair.theirs)

    async let arrived = listening.lines(1)
    try await wire.send(Array(sent.utf8))
    let said = await arrived
    await channel.letGo()

    #expect(said == [sent], "byte-identical, and exactly one message")
  }

  // @use-case:end wire.stress.a-reply-larger-than-any-buffer-arrives-byte-identical#unit-tests.three-megabytes-arrive-as-one-message-byte-identical

  // @use-case:wire.stress.a-reply-larger-than-any-buffer-arrives-byte-identical#unit-tests.a-far-end-that-reads-slowly-costs-correctness-nothing
  @Test(.soak) func `a far end that reads slowly costs correctness nothing`() async throws {
    let pair = SocketPair()
    let channel = MockCountedChannel(over: DescriptorChannel(descriptor: pair.mine))
    let wire = ConnectionWire(over: channel)
    let sent = Self.reply(of: 1024 * 1024)
    let listening = WholeLines(on: pair.theirs)

    // The reader starts only once the sender is waiting for room, so the
    // sender spends this test stuck behind a full buffer — which is the state
    // the rule is about.
    async let arrived: [String] = {
      await channel.waited(1)
      return await listening.lines(1)
    }()
    try await wire.send(Array(sent.utf8))
    let said = await arrived
    await channel.letGo()

    #expect(said == [sent])
  }

  // @use-case:end wire.stress.a-reply-larger-than-any-buffer-arrives-byte-identical#unit-tests.a-far-end-that-reads-slowly-costs-correctness-nothing

  // @use-case:wire.stress.a-reply-larger-than-any-buffer-arrives-byte-identical#unit-tests.a-message-of-multi-byte-characters-is-not-mangled
  @Test(.soak) func `a message of multi-byte characters is not mangled`() async throws {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine)
    let wire = ConnectionWire(over: channel)
    // Every character is several bytes, so a message split on a byte boundary
    // mid-character comes back as a replacement character rather than as itself.
    let sent = String(repeating: "日本語🙂λ", count: 60000)
    let listening = WholeLines(on: pair.theirs)

    async let arrived = listening.lines(1)
    try await wire.send(Array(sent.utf8))
    let said = await arrived
    await channel.letGo()

    #expect(said == [sent])
  }

  // @use-case:end wire.stress.a-reply-larger-than-any-buffer-arrives-byte-identical#unit-tests.a-message-of-multi-byte-characters-is-not-mangled

  // @use-case:wire.stress.a-reply-larger-than-any-buffer-arrives-byte-identical#unit-tests.many-large-messages-in-a-row-all-arrive-whole-and-in-order
  @Test(.soak) func `many large messages in a row all arrive whole and in order`() async throws {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine)
    let wire = ConnectionWire(over: channel)
    let sent = (1 ... 12).map { String(repeating: "\($0 % 10)", count: $0 * 60000) }
    let listening = WholeLines(on: pair.theirs)

    async let arrived = listening.lines(sent.count)
    for message in sent {
      try await wire.send(Array(message.utf8))
    }
    let said = await arrived
    await channel.letGo()

    #expect(said == sent, "whole, and in the order they were claimed")
  }
  // @use-case:end wire.stress.a-reply-larger-than-any-buffer-arrives-byte-identical#unit-tests.many-large-messages-in-a-row-all-arrive-whole-and-in-order
}

// MARK: - Helpers

private extension AReplyLargerThanAnyBufferArrivesByteIdenticalTests {
  /// A reply of this many bytes whose content varies, so a message assembled
  /// out of order or from the wrong offset does not happen to match.
  static func reply(of bytes: Int) -> String {
    var said = ""
    said.reserveCapacity(bytes)
    var number = 0
    while said.utf8.count < bytes {
      said += "\(number) "
      number += 1
    }
    return String(said.prefix(bytes))
  }
}
