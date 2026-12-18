import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// A unix address is 104 bytes and no more, which a real path can miss: a
/// records root under a temporary directory spends most of the budget before
/// cowork adds anything. A TRUNCATED address is a different address, and quite
/// possibly somebody else's, so this is refused rather than shortened.
@Suite("wire.address.a-path-too-long-is-refused-by-name")
struct APathTooLongIsRefusedByNameTests {
  // @use-case:wire.address.a-path-too-long-is-refused-by-name#unit-tests.a-path-past-the-ceiling-is-refused-by-name-saying-which-and-how-far
  @Test func `a path past the ceiling is refused by name, saying which and how far`() {
    let configuration = "/\(String(repeating: "d", count: 200))/config.toml"

    guard case let .pathTooLongForASocket(path, ceiling) = refusal(for: configuration) else {
      Issue.record("a path that will not fit must be refused by name")
      return
    }
    #expect(path.hasSuffix("config.toml.sock"))
    #expect(ceiling == SocketAddress.ceiling)
    #expect("\(SocketRefusal.pathTooLongForASocket(path, ceiling: ceiling))".contains("\(ceiling)"))
  }

  // @use-case:end wire.address.a-path-too-long-is-refused-by-name#unit-tests.a-path-past-the-ceiling-is-refused-by-name-saying-which-and-how-far

  // @use-case:wire.address.a-path-too-long-is-refused-by-name#unit-tests.where-the-ceiling-falls
  @Test(arguments: [
    ("one byte under the ceiling fits", -1, true),
    ("exactly at the ceiling fits", 0, true),
    ("one byte past the ceiling does not", 1, false),
    ("far past the ceiling does not", 40, false),
  ]) func `where the ceiling falls`(_ what: String, over: Int, fits: Bool) {
    let configuration = padded(toSocketBytes: SocketAddress.ceiling + over)

    let made = (try? SocketAddress(forConfigurationAt: configuration)) != nil

    #expect(made == fits, "\(what)")
  }

  // @use-case:end wire.address.a-path-too-long-is-refused-by-name#unit-tests.where-the-ceiling-falls

  // @use-case:wire.address.a-path-too-long-is-refused-by-name#unit-tests.the-ceiling-counts-bytes-as-the-kernel-does-not-characters
  @Test func `the ceiling counts bytes, as the kernel does, not characters`() {
    // Every one of these is a single Character and three bytes on the wire.
    let characters = (SocketAddress.ceiling / 3) + 1
    let configuration = "/\(String(repeating: "日", count: characters))/c.toml"

    #expect(configuration.count < SocketAddress.ceiling, "it would fit if we counted characters")
    #expect((try? SocketAddress(forConfigurationAt: configuration)) == nil, "and it does not")
  }

  // @use-case:end wire.address.a-path-too-long-is-refused-by-name#unit-tests.the-ceiling-counts-bytes-as-the-kernel-does-not-characters

  // @use-case:wire.address.a-path-too-long-is-refused-by-name#unit-tests.no-address-is-ever-produced-by-shortening-the-path-that-was-asked-for
  @Test func `no address is ever produced by shortening the path that was asked for`() throws {
    let configuration = padded(toSocketBytes: SocketAddress.ceiling)

    let address = try SocketAddress(forConfigurationAt: configuration)

    #expect(address.path == DaemonPaths(configuration: configuration).socket)
  }
  // @use-case:end wire.address.a-path-too-long-is-refused-by-name#unit-tests.no-address-is-ever-produced-by-shortening-the-path-that-was-asked-for
}

// MARK: - Helpers

private extension APathTooLongIsRefusedByNameTests {
  /// A configuration path whose socket comes out at exactly this many bytes.
  func padded(toSocketBytes bytes: Int) -> String {
    var directory = "/d"
    while DaemonPaths(configuration: "\(directory)/c.toml").socket.utf8.count < bytes {
      directory += "d"
    }
    return "\(directory)/c.toml"
  }

  func refusal(for configuration: String) -> SocketRefusal? {
    do {
      _ = try SocketAddress(forConfigurationAt: configuration)
      return nil
    } catch {
      return error
    }
  }
}
