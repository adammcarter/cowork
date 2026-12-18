import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

@Suite("wire.connections.a-connection-from-another-account-is-refused", .timeLimit(.minutes(1)))
struct AConnectionFromAnotherAccountIsRefusedTests {
  // @use-case:wire.connections.a-connection-from-another-account-is-refused#unit-tests.peer-credentials-gate-delivery-and-refusals-are-counted
  @Test(arguments: ["foreign", "unreadable", "ours"])
  func `peer credentials gate delivery and refusals are counted`(kind: String) async throws {
    let root = try TemporaryRoot()
    let pair = SocketPair()
    let calls = MockScriptedAccept([.accepted(pair.mine), .failed(EBADF)])
    let identity =
      MockStatedPeerIdentity(kind == "unreadable" ? .failure(POSIXError(.EIO)) :
        .success(kind == "ours" ? geteuid() : geteuid() + 1))
    let listener = UnixListener(accepting: calls, identifying: identity)
    try await listener.take(SocketAddress(forConfigurationAt: root.configuration))
    pair.disown(pair.mine)
    var delivered = 0
    for await channel in await listener.connections() {
      delivered += 1
      await channel.letGo()
    }
    #expect(delivered == (kind == "ours" ? 1 : 0))
    #expect(await listener.refusedConnectionCount == (kind == "ours" ? 0 : 1))
    if kind != "ours" {
      let reason = await listener.connectionRefusal?.description ?? ""
      #expect(reason.contains(kind == "foreign" ? "uid \(geteuid() + 1)" : "errno 5"))
    }
    #expect(await pair.sawTheirEnd(gone: pair.theirs))
    await listener.letGo()
  }

  // @use-case:end wire.connections.a-connection-from-another-account-is-refused#unit-tests.peer-credentials-gate-delivery-and-refusals-are-counted

  // @use-case:wire.connections.a-connection-from-another-account-is-refused#unit-tests.real-kernel-credentials-identify-our-peer
  @Test func `real kernel credentials identify our peer`() throws {
    let pair = SocketPair()
    let identity: any PeerIdentifying = KernelPeerIdentity()
    #expect(try identity.uid(of: pair.mine) == geteuid())
  }
  // @use-case:end wire.connections.a-connection-from-another-account-is-refused#unit-tests.real-kernel-credentials-identify-our-peer
}
