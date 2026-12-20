import Darwin
import Testing
import TestSupport
@testable import CoworkTransport

/// Who closes what is a rule rather than a habit. A transport that closes
/// whatever it was handed takes a descriptor out from under the caller that
/// opened it, and the caller finds out at its next read.
@Suite("wire.connections.a-handed-in-descriptor-is-not-closed", .timeLimit(.minutes(1)))
struct AHandedInDescriptorIsNotClosedTests {
  // @use-case:wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.a-handed-in-descriptor-is-still-open-after-the-wire-is-let-go
  @Test func `a handed-in descriptor is still open after the wire is let go`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine)

    await channel.letGo()

    #expect(pair.theirEndIsStillOpen(pair.theirs), "it was never the transport's to close")
  }

  // @use-case:end wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.a-handed-in-descriptor-is-still-open-after-the-wire-is-let-go

  // @use-case:wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.and-it-is-still-usable
  @Test func `and it is still usable`() async throws {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine)
    await channel.letGo()

    let mine = DescriptorChannel(descriptor: pair.mine)
    try await ConnectionWire(over: mine).send(Array("still here".utf8))

    #expect(pair.everythingWaiting(on: pair.theirs) == Array("still here\n".utf8))
  }

  // @use-case:end wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.and-it-is-still-usable

  // @use-case:wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.two-wires-over-one-handed-in-descriptor-leave-it-open
  @Test func `two wires over one handed-in descriptor leave it open`() async {
    let pair = SocketPair()

    await DescriptorChannel(descriptor: pair.mine).letGo()
    await DescriptorChannel(descriptor: pair.mine).letGo()

    #expect(pair.theirEndIsStillOpen(pair.theirs))
  }

  // @use-case:end wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.two-wires-over-one-handed-in-descriptor-leave-it-open

  // @use-case:wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.letting-go-without-ever-reading-or-writing-changes-nothing
  @Test func `letting go without ever reading or writing changes nothing`() async {
    let pair = SocketPair()

    await DescriptorChannel(descriptor: pair.mine).letGo()

    #expect(pair.theirEndIsStillOpen(pair.theirs))
  }

  // @use-case:end wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.letting-go-without-ever-reading-or-writing-changes-nothing

  // @use-case:wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.ownership-is-stated-when-the-wire-is-made-not-guessed-from-use
  @Test func `ownership is stated when the wire is made, not guessed from use`() async {
    let owned = SocketPair()
    let borrowed = SocketPair()
    owned.disown(owned.mine)

    await DescriptorChannel(descriptor: owned.mine, owning: true).letGo()
    await DescriptorChannel(descriptor: borrowed.mine, owning: false).letGo()

    #expect(await owned.sawTheirEnd(gone: owned.theirs))
    #expect(borrowed.theirEndIsStillOpen(borrowed.theirs))
  }

  // @use-case:end wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.ownership-is-stated-when-the-wire-is-made-not-guessed-from-use

  // @use-case:wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.a-write-never-lands-in-the-numbers-next-owner
  @Test func `a write never lands in the number's next owner`() async {
    let pair = SocketPair()
    let next = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine)

    // The caller closes its descriptor and the kernel hands the number to
    // another connection, in one step.
    dup2(next.mine, pair.mine)

    await #expect(throws: WireFault.theFarEndHasGone) {
      try await channel.push(Array("meant for the old connection".utf8)[...])
    }
    #expect(next.everythingWaiting(on: next.theirs).isEmpty, "the new owner hears nothing")
  }
  // @use-case:end wire.connections.a-handed-in-descriptor-is-not-closed#unit-tests.a-write-never-lands-in-the-numbers-next-owner
}
