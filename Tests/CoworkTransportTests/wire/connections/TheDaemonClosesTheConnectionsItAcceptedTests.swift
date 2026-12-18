import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A daemon that never closes what it accepted runs out of descriptors, and it
/// does it after a few hundred sessions rather than in a test.
///
/// Every check here asks the FAR END whether this one went, not whether the
/// descriptor number is still open: a number that has been closed may since
/// have been handed out again, and then the question answers yes about somebody
/// else's connection.
@Suite("wire.connections.the-daemon-closes-the-connections-it-accepted", .timeLimit(.minutes(1)))
struct TheDaemonClosesTheConnectionsItAcceptedTests {
  // @use-case:wire.connections.the-daemon-closes-the-connections-it-accepted#unit-tests.a-connection-the-daemon-accepted-is-closed-when-it-is-let-go
  @Test func `a connection the daemon accepted is closed when it is let go`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, owning: true)
    pair.disown(pair.mine)

    await channel.letGo()

    #expect(await pair.sawTheirEnd(gone: pair.theirs), "the daemon owns what it accepted")
  }

  // @use-case:end wire.connections.the-daemon-closes-the-connections-it-accepted#unit-tests.a-connection-the-daemon-accepted-is-closed-when-it-is-let-go

  // @use-case:wire.connections.the-daemon-closes-the-connections-it-accepted#unit-tests.letting-go-twice-closes-one-descriptor-once
  @Test func `letting go twice closes one descriptor once`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, owning: true)
    pair.disown(pair.mine)

    await channel.letGo()
    await channel.letGo()

    #expect(await pair.sawTheirEnd(gone: pair.theirs))
  }

  // @use-case:end wire.connections.the-daemon-closes-the-connections-it-accepted#unit-tests.letting-go-twice-closes-one-descriptor-once

  // @use-case:wire.connections.the-daemon-closes-the-connections-it-accepted#unit-tests.letting-go-after-the-far-end-has-already-gone-is-still-a-close
  @Test func `letting go after the far end has already gone is still a close`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine, owning: true)
    pair.disown(pair.mine)
    pair.theyHangUp()

    await channel.letGo()

    // Nothing to observe from a far end that has gone; what matters is that the
    // channel refuses to carry anything more rather than writing into a
    // descriptor it no longer owns.
    await #expect(throws: WireFault.theWireHasBeenLetGo) {
      _ = try await channel.push(Array("anything".utf8)[...])
    }
  }

  // @use-case:end wire.connections.the-daemon-closes-the-connections-it-accepted#unit-tests.letting-go-after-the-far-end-has-already-gone-is-still-a-close

  // @use-case:wire.connections.the-daemon-closes-the-connections-it-accepted#unit-tests.many-connections-accepted-and-let-go-in-turn-leave-nothing-behind
  @Test func `many connections accepted and let go in turn leave nothing behind`() async {
    var pairs: [SocketPair] = []
    for _ in 1 ... 50 {
      let pair = SocketPair()
      let channel = DescriptorChannel(descriptor: pair.mine, owning: true)
      pair.disown(pair.mine)
      await channel.letGo()
      pairs.append(pair)
    }

    var went = 0
    for pair in pairs where await pair.sawTheirEnd(gone: pair.theirs) {
      went += 1
    }
    #expect(went == pairs.count, "every one of the fifty far ends saw its end go")
  }
  // @use-case:end wire.connections.the-daemon-closes-the-connections-it-accepted#unit-tests.many-connections-accepted-and-let-go-in-turn-leave-nothing-behind
}
