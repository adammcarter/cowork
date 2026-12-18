import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// One daemon per configuration file is what a cowork IS, and putting the
/// socket beside that file is what makes it true without anybody arranging it:
/// a session pointing its configuration somewhere else gets a daemon of its own
/// for free, which is what keeps a test's daemon off the owner's socket.
@Suite("wire.address.the-socket-sits-beside-the-configuration")
struct TheSocketSitsBesideTheConfigurationTests {
  // @use-case:wire.address.the-socket-sits-beside-the-configuration#unit-tests.the-socket-is-under-the-run-directory-beside-the-configuration
  @Test func `the socket is under the run directory beside the configuration`() throws {
    let address = try SocketAddress(forConfigurationAt: "/home/someone/.cowork/config.toml")

    #expect(address.directory == "/home/someone/.cowork/run/")
    #expect(address.path == "/home/someone/.cowork/run/config.toml.sock")
  }

  // @use-case:end wire.address.the-socket-sits-beside-the-configuration#unit-tests.the-socket-is-under-the-run-directory-beside-the-configuration

  // @use-case:wire.address.the-socket-sits-beside-the-configuration#unit-tests.two-configuration-files-side-by-side-get-two-different-sockets
  @Test func `two configuration files side by side get two different sockets`() throws {
    let one = try SocketAddress(forConfigurationAt: "/w/config.toml")
    let other = try SocketAddress(forConfigurationAt: "/w/other.toml")

    #expect(one.path != other.path)
    #expect(one.directory == other.directory, "and they share the one run directory")
  }

  // @use-case:end wire.address.the-socket-sits-beside-the-configuration#unit-tests.two-configuration-files-side-by-side-get-two-different-sockets

  // @use-case:wire.address.the-socket-sits-beside-the-configuration#unit-tests.the-directory-is-owner-only-and-the-socket-is-owner-only-from-the-first-moment
  @Test func `the directory is owner-only and the socket is owner-only, from the first moment`()
    async throws
  {
    let root = try TemporaryRoot()
    let address = try SocketAddress(forConfigurationAt: root.configuration)
    let listener = UnixListener()

    try await listener.take(address)
    defer { Task { await listener.letGo() } }

    #expect(mode(of: address.directory) == 0o700)
    #expect(mode(of: address.path) == 0o600)
  }

  // @use-case:end wire.address.the-socket-sits-beside-the-configuration#unit-tests.the-directory-is-owner-only-and-the-socket-is-owner-only-from-the-first-moment

  // @use-case:wire.address.the-socket-sits-beside-the-configuration#unit-tests.a-run-directory-reachable-by-anybody-else-is-refused-by-name
  @Test func `a run directory reachable by anybody else is refused by name`() async throws {
    let root = try TemporaryRoot()
    let path = root.configuration
    let address = try SocketAddress(forConfigurationAt: path)
    try FileManager.default.createDirectory(
      at: URL(filePath: address.directory),
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o755],
    )

    await #expect(throws: SocketRefusal.self) {
      try await UnixListener().take(address)
    }
  }

  // @use-case:end wire.address.the-socket-sits-beside-the-configuration#unit-tests.a-run-directory-reachable-by-anybody-else-is-refused-by-name

  // @use-case:wire.address.the-socket-sits-beside-the-configuration#unit-tests.a-configuration-with-no-directory-part-still-has-a-socket-beside-it
  @Test func `a configuration with no directory part still has a socket beside it`() throws {
    let address = try SocketAddress(forConfigurationAt: "config.toml")

    #expect(address.path.hasSuffix("run/config.toml.sock"))
  }
  // @use-case:end wire.address.the-socket-sits-beside-the-configuration#unit-tests.a-configuration-with-no-directory-part-still-has-a-socket-beside-it
}

// MARK: - Helpers

private extension TheSocketSitsBesideTheConfigurationTests {
  func mode(of path: String) -> UInt16 {
    var status = stat()
    guard stat(path, &status) == 0 else { return 0 }
    return UInt16(status.st_mode & 0o777)
  }
}
