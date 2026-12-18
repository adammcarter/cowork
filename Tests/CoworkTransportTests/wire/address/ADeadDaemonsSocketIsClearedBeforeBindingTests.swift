import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A socket file left by a daemon that crashed is LITTER, and litter must not
/// lock a user out of their own machine forever. Clearing it is safe only
/// because whoever gets here holds the lock, which is the proof that nobody is
/// serving through it.
@Suite("wire.address.a-dead-daemons-socket-is-cleared-before-binding")
struct ADeadDaemonsSocketIsClearedBeforeBindingTests {
  // @use-case:wire.address.a-dead-daemons-socket-is-cleared-before-binding#unit-tests.a-real-socket-file-left-behind-is-cleared-and-the-address-is-taken
  @Test func `a real socket file left behind is cleared and the address is taken`() async throws {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)
    try leaveLitter(at: address, asASocket: true)

    let listener = UnixListener()
    try await listener.take(address)
    defer { Task { await listener.letGo() } }

    #expect(connects(to: address.path), "connections arrive on it")
  }

  // @use-case:end wire.address.a-dead-daemons-socket-is-cleared-before-binding#unit-tests.a-real-socket-file-left-behind-is-cleared-and-the-address-is-taken

  // @use-case:wire.address.a-dead-daemons-socket-is-cleared-before-binding#unit-tests.whatever-the-litter-is-the-address-is-taken
  @Test(arguments: [
    ("litter that is a socket", true),
    ("litter that is a plain file", false),
  ]) func `whatever the litter is, the address is taken`(
    _ what: String, asASocket: Bool,
  ) async throws {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)
    try leaveLitter(at: address, asASocket: asASocket)

    let listener = UnixListener()
    try await listener.take(address)
    defer { Task { await listener.letGo() } }

    #expect(connects(to: address.path), "\(what)")
  }

  // @use-case:end wire.address.a-dead-daemons-socket-is-cleared-before-binding#unit-tests.whatever-the-litter-is-the-address-is-taken

  // @use-case:wire.address.a-dead-daemons-socket-is-cleared-before-binding#unit-tests.an-address-with-nothing-there-is-taken-without-complaint
  @Test func `an address with nothing there is taken without complaint`() async throws {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)

    let listener = UnixListener()
    try await listener.take(address)
    defer { Task { await listener.letGo() } }

    #expect(connects(to: address.path))
  }

  // @use-case:end wire.address.a-dead-daemons-socket-is-cleared-before-binding#unit-tests.an-address-with-nothing-there-is-taken-without-complaint

  // @use-case:wire.address.a-dead-daemons-socket-is-cleared-before-binding#unit-tests.the-clearing-happens-before-the-bind-and-the-fake-says-so-too
  @Test func `the clearing happens before the bind, and the fake says so too`() async throws {
    let listener = MemoryListener()
    let address = try SocketAddress(forConfigurationAt: "/w/config.toml")
    await listener.leftByADeadCowork(at: address.path)

    try await listener.take(address)

    #expect(await listener.cleared == [address.path])
    #expect(await listener.hasLitter(at: address.path) == false, "cleared before binding")
  }

  // @use-case:end wire.address.a-dead-daemons-socket-is-cleared-before-binding#unit-tests.the-clearing-happens-before-the-bind-and-the-fake-says-so-too

  // @use-case:wire.address.a-dead-daemons-socket-is-cleared-before-binding#unit-tests.taking-twice-in-a-row-is-taking-once
  @Test func `taking twice in a row is taking once`() async throws {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)

    let listener = UnixListener()
    try await listener.take(address)
    try await listener.take(address)
    defer { Task { await listener.letGo() } }

    #expect(connects(to: address.path))
  }
  // @use-case:end wire.address.a-dead-daemons-socket-is-cleared-before-binding#unit-tests.taking-twice-in-a-row-is-taking-once
}

// MARK: - Helpers

private extension ADeadDaemonsSocketIsClearedBeforeBindingTests {
  /// What a daemon that died leaves at the address: either a real socket file
  /// nobody is listening on, or an ordinary file in the way. Bound and then
  /// simply dropped, with no unlink, exactly as a crash leaves it.
  func leaveLitter(at address: SocketAddress, asASocket: Bool) throws {
    try FileManager.default.createDirectory(
      at: URL(filePath: address.directory),
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700],
    )
    guard asASocket else {
      try Data().write(to: URL(filePath: address.path))
      return
    }
    let abandoned = socket(AF_UNIX, SOCK_STREAM, 0)
    var wanted = sockaddr_un()
    wanted.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &wanted.sun_path) { $0.copyBytes(from: Array(address.path.utf8)) }
    _ = withUnsafePointer(to: &wanted) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(abandoned, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    close(abandoned)
  }

  /// Whether anything is serving at this path.
  func connects(to path: String) -> Bool {
    let end = socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(end) }
    var wanted = sockaddr_un()
    wanted.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &wanted.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
    return withUnsafePointer(to: &wanted) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(end, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
      }
    }
  }
}
