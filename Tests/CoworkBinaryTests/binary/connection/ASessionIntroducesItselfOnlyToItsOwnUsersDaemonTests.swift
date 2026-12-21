import CoworkContract
import CoworkTransport
import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkCLI

/// The kernel names one account in a test, so another account's daemon is a
/// stated identity in front of a real listening socket.
@Suite(
  "binary.connection.a-session-introduces-itself-only-to-its-own-users-daemon",
  .timeLimit(.minutes(1)),
)
struct ASessionIntroducesItselfOnlyToItsOwnUsersDaemonTests {
  // @use-case:binary.connection.a-session-introduces-itself-only-to-its-own-users-daemon#unit-tests.another-accounts-daemon-hears-nothing
  @Test func `another account's daemon hears nothing and the session says why`() async throws {
    let (failure, heard) = try await connect(identifiedAs: .success(geteuid() + 1))

    #expect(heard.isEmpty, "\(heard.count) bytes reached a process that is not this user's")
    #expect(failure?.message.hasPrefix("cowork: error daemon.peer_not_ours") == true, "\(failure)")
    #expect(failure?.message.contains("uid \(geteuid() + 1)") == true)
    #expect(failure?.status == 74)
  }

  // @use-case:end binary.connection.a-session-introduces-itself-only-to-its-own-users-daemon#unit-tests.another-accounts-daemon-hears-nothing

  // @use-case:binary.connection.a-session-introduces-itself-only-to-its-own-users-daemon#unit-tests.an-unnamed-peer-hears-nothing
  @Test func `a daemon whose account cannot be read hears nothing`() async throws {
    let (failure, heard) = try await connect(identifiedAs: .failure(POSIXError(.EIO)))

    #expect(heard.isEmpty, "\(heard.count) bytes reached a process nobody identified")
    #expect(failure?.message == "cowork: error daemon.peer_unidentified")
    #expect(failure?.status == 74)
  }

  // @use-case:end binary.connection.a-session-introduces-itself-only-to-its-own-users-daemon#unit-tests.an-unnamed-peer-hears-nothing

  // @use-case:binary.connection.a-session-introduces-itself-only-to-its-own-users-daemon#unit-tests.our-own-daemon-hears-the-hello
  @Test func `this user's own daemon, named by the kernel, hears the hello`() async throws {
    let (_, heard) = try await connect(using: UnixConnecting())

    #expect(String(decoding: heard, as: UTF8.self).contains(Self.canary))
  }
  // @use-case:end binary.connection.a-session-introduces-itself-only-to-its-own-users-daemon#unit-tests.our-own-daemon-hears-the-hello
}

private extension ASessionIntroducesItselfOnlyToItsOwnUsersDaemonTests {
  static let canary = "a-value-only-our-daemon-may-read"

  func connect(
    identifiedAs identity: Result<uid_t, POSIXError>,
  ) async throws -> (BinaryFailure?, [UInt8]) {
    try await connect(using: UnixConnecting(identifying: MockStatedPeerIdentity(identity)))
  }

  /// One whole connect against a real listener that never greets: how it
  /// failed, and every byte the listener was sent before the session let go.
  func connect(using connecting: UnixConnecting) async throws -> (BinaryFailure?, [UInt8]) {
    let root = try TemporaryRoot()
    let listener = UnixListener()
    try await listener.take(SocketAddress(forConfigurationAt: root.configuration))
    let arrivals = await listener.connections()
    let hearing = Task {
      var heard: [UInt8] = []
      for await channel in arrivals {
        for await bytes in await channel.bytes() {
          heard += bytes
          if heard.last == UInt8(ascii: "\n") {
            break
          }
        }
        await channel.letGo()
        break
      }
      return heard
    }

    var failure: BinaryFailure?
    do {
      let link = try await SessionConnector(
        host: LocalConnection(connecting: connecting),
        delay: .zero,
        attempts: 1,
      ).connect(StatedHello.says(
        environment: ["CANARY": Self.canary],
        configurationPath: root.configuration,
      ))
      await link.close()
    } catch {
      failure = error as? BinaryFailure
    }

    let heard = await hearing.value
    await listener.letGo()
    return (failure, heard)
  }
}
