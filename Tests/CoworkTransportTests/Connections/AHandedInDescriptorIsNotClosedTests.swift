//: @use-case:wire.connections.a_handed_in_descriptor_is_not_closed
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Who closes what is a rule rather than a habit. A transport that closes
/// whatever it was handed takes a descriptor out from under the caller that
/// opened it, and the caller finds out at its next read.
@Suite("wire.connections.a_handed_in_descriptor_is_not_closed")
struct AHandedInDescriptorIsNotClosedTests {
  @Test func `a handed-in descriptor is still open after the wire is let go`() async {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine)

    await channel.letGo()

    #expect(
      await !pair.sawTheirEnd(gone: pair.theirs, within: .milliseconds(200)),
      "it was never the transport's to close",
    )
  }

  @Test func `and it is still usable`() async throws {
    let pair = SocketPair()
    let channel = DescriptorChannel(descriptor: pair.mine)
    await channel.letGo()

    let mine = DescriptorChannel(descriptor: pair.mine)
    try await ConnectionWire(over: mine).send(Array("still here".utf8))

    #expect(pair.everythingWaiting(on: pair.theirs) == Array("still here\n".utf8))
  }

  @Test func `two wires over one handed-in descriptor leave it open`() async {
    let pair = SocketPair()

    await DescriptorChannel(descriptor: pair.mine).letGo()
    await DescriptorChannel(descriptor: pair.mine).letGo()

    #expect(await !pair.sawTheirEnd(gone: pair.theirs, within: .milliseconds(200)))
  }

  @Test func `letting go without ever reading or writing changes nothing`() async {
    let pair = SocketPair()

    await DescriptorChannel(descriptor: pair.mine).letGo()

    #expect(await !pair.sawTheirEnd(gone: pair.theirs, within: .milliseconds(200)))
  }

  @Test func `ownership is stated when the wire is made, not guessed from use`() async {
    let owned = SocketPair()
    let borrowed = SocketPair()
    owned.disown(owned.mine)

    await DescriptorChannel(descriptor: owned.mine, owning: true).letGo()
    await DescriptorChannel(descriptor: borrowed.mine, owning: false).letGo()

    #expect(await owned.sawTheirEnd(gone: owned.theirs))
    #expect(await !borrowed.sawTheirEnd(gone: borrowed.theirs, within: .milliseconds(200)))
  }
}

//: @use-case:end wire.connections.a_handed_in_descriptor_is_not_closed
