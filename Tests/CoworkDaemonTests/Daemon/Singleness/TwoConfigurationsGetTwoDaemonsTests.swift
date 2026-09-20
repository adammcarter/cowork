//: @use-case:daemon.singleness.two_configurations_get_two_daemons
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// One configuration file is one daemon, and a session pointing somewhere else
/// gets a daemon of its own for free. That is what keeps a test's daemon off
/// the owner's lock without anybody remembering to arrange it — and it only
/// holds if the lock is named after the FILE, not just the directory it is in.
@Suite("daemon.singleness.two_configurations_get_two_daemons")
struct TwoConfigurationsGetTwoDaemonsTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  @Test(arguments: Adopter.allCases)
  func `two configurations in different directories are two locks`(adopter: Adopter) async throws {
    let locking = try Self.locking(adopter)
    let one = try TemporaryRoot()
    let other = try TemporaryRoot()

    let first = try await locking.take(
      for: one.url.appending(path: "config.toml").path(percentEncoded: false),
    )
    let second = try await locking.take(
      for: other.url.appending(path: "config.toml").path(percentEncoded: false),
    )

    #expect(first.path != second.path)
    await first.release()
    await second.release()
  }

  @Test(arguments: Adopter.allCases)
  func `two configuration files side by side are two locks`(adopter: Adopter) async throws {
    let locking = try Self.locking(adopter)
    let root = try TemporaryRoot()

    let first = try await locking.take(
      for: root.url.appending(path: "config.toml").path(percentEncoded: false),
    )
    let second = try await locking.take(
      for: root.url.appending(path: "other.toml").path(percentEncoded: false),
    )

    #expect(first.path != second.path)
    await first.release()
    await second.release()
  }

  @Test(arguments: Hostile.strings.filter { Self.canBeAFileName($0) })
  func `the same configuration path always names the same lock`(name: String) {
    let path = "/somewhere/\(name)"
    #expect(DaemonPaths(configuration: path).lock == DaemonPaths(configuration: path).lock)
    #expect(DaemonPaths(configuration: path).lock != DaemonPaths(configuration: "/somewhere/other")
      .lock)
  }
}

// MARK: - Helpers

private extension TwoConfigurationsGetTwoDaemonsTests {
  static func locking(_ adopter: Adopter) throws -> any Locking {
    adopter == .real ? FileLock() : MockLock()
  }

  /// A name a file can actually have: no separator, no terminator, not empty
  /// and not one of the two names every directory already has.
  static func canBeAFileName(_ candidate: String) -> Bool {
    !candidate.isEmpty && !candidate.contains("/") && !candidate.contains("\0")
      && candidate != "." && candidate != ".." && candidate.utf8.count < 200
  }
}

//: @use-case:end daemon.singleness.two_configurations_get_two_daemons
