import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A race is a thing that passes once and fails at four in the afternoon. The
/// splice that cost a client a parse error on 2026-09-02 was invisible at one
/// message and obvious at a thousand, so this drives eight REAL connections with
/// many senders each and checks every line that comes back is one whole message
/// somebody sent.
@Suite("wire.stress.many-connections-at-once-never-interleave-a-message")
struct ManyConnectionsAtOnceNeverInterleaveAMessageTests {
  // @use-case:wire.stress.many-connections-at-once-never-interleave-a-message#unit-tests.eight-connections-many-senders-each-and-no-line-is-spliced
  @Test(.soak) func `eight connections, many senders each, and no line is spliced`() async {
    let busy = (1 ... 8).map { Connection(number: $0) }

    let arrived = await everythingSaid(on: busy)

    for one in busy {
      let lines = arrived[one.number] ?? []
      #expect(Set(lines) == Set(one.sending), "connection \(one.number): every line was sent")
      #expect(lines.count == one.sending.count, "and none arrived twice or went missing")
    }
  }

  // @use-case:end wire.stress.many-connections-at-once-never-interleave-a-message#unit-tests.eight-connections-many-senders-each-and-no-line-is-spliced

  // @use-case:wire.stress.many-connections-at-once-never-interleave-a-message#unit-tests.messages-of-wildly-different-sizes-share-one-connection
  @Test(.soak) func `messages of wildly different sizes share one connection`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine)
    let wire = ConnectionWire(over: channel)
    let sending = (1 ... 40).map { String(repeating: "\($0 % 10)", count: $0 * $0 * 40) }
    let listening = WholeLines(on: pair.theirs)

    async let arrived = listening.lines(sending.count)
    await withTaskGroup(of: Void.self) { senders in
      for message in sending {
        senders.addTask { try? await wire.send(Array(message.utf8)) }
      }
    }
    let said = await arrived
    await channel.letGo()

    #expect(Set(said) == Set(sending))
  }

  // @use-case:end wire.stress.many-connections-at-once-never-interleave-a-message#unit-tests.messages-of-wildly-different-sizes-share-one-connection

  // @use-case:wire.stress.many-connections-at-once-never-interleave-a-message#unit-tests.a-connection-going-away-mid-run-costs-the-others-nothing
  @Test(.soak) func `a connection going away mid-run costs the others nothing`() async {
    let leaving = SocketPair()
    let staying = (1 ... 4).map { Connection(number: $0) }
    let abandoned = DescriptorChannel(descriptor: leaving.mine)
    let doomed = ConnectionWire(over: abandoned)
    leaving.theyHangUp()

    async let others = everythingSaid(on: staying)
    /// Whatever this answers is THIS sender's business and nobody else's: a
    /// session that quit must never cost the others their messages.
    try? await doomed.send(Array(String(repeating: "gone", count: 40000).utf8))
    let arrived = await others
    await abandoned.letGo()

    for one in staying {
      #expect(Set(arrived[one.number] ?? []) == Set(one.sending), "connection \(one.number)")
    }
  }
  // @use-case:end wire.stress.many-connections-at-once-never-interleave-a-message#unit-tests.a-connection-going-away-mid-run-costs-the-others-nothing
}

// MARK: - Helpers

private extension ManyConnectionsAtOnceNeverInterleaveAMessageTests {
  /// Every connection driven at once, and what each far end saw.
  func everythingSaid(on busy: [Connection]) async -> [Int: [String]] {
    await withTaskGroup(of: (Int, [String]).self) { running in
      for one in busy {
        running.addTask { await (one.number, one.exchanged()) }
      }
      var said: [Int: [String]] = [:]
      for await (number, lines) in running {
        said[number] = lines
      }
      return said
    }
  }
}

private extension ManyConnectionsAtOnceNeverInterleaveAMessageTests {
  /// One real connection with several senders on it, and whoever is listening at
  /// the far end.
  struct Connection: Sendable {
    let number: Int
    /// Large and small, deliberately mixed: a splice shows up where a long
    /// message is interrupted by a short one.
    let sending: [String]

    private let pair = SocketPair()
    private let channel: DescriptorChannel
    private let wire: ConnectionWire
    private let listening: WholeLines

    init(number: Int) {
      self.number = number
      sending = [1, 20, 4000, 90000, 3, 250_000, 60, 40000].enumerated().map { index, size in
        "c\(number)m\(index)" + String(repeating: "\(index)", count: size)
      }
      channel = DescriptorChannel(descriptor: pair.mine)
      wire = ConnectionWire(over: channel)
      listening = WholeLines(on: pair.theirs)
    }

    /// Every message at once, from a task each, and the whole lines the far end
    /// saw. Read WHILE they are sent, because none of them fits in a socket
    /// buffer and a sender with nobody reading never finishes.
    ///
    /// The channel is let go at the end: a channel reads on a thread of its own,
    /// and a soak that opens dozens and closes none runs out of threads.
    func exchanged() async -> [String] {
      let wire = wire
      async let heard = listening.lines(sending.count)
      await withTaskGroup(of: Void.self) { senders in
        for message in sending {
          senders.addTask { try? await wire.send(Array(message.utf8)) }
        }
      }
      let said = await heard
      await channel.letGo()
      return said
    }
  }
}
