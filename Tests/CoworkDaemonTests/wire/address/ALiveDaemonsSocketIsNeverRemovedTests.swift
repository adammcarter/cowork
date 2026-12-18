import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// Clearing the address is safe ONLY because whoever does it holds the lock. A
/// cowork that lost the race must never reach the address at all: the version
/// that guesses sometimes unlinks a serving daemon's socket, and then every
/// session already attached is cut off by somebody merely running cowork.
@Suite("wire.address.a-live-daemons-socket-is-never-removed", .timeLimit(.minutes(1)))
struct ALiveDaemonsSocketIsNeverRemovedTests {
  // @use-case:wire.address.a-live-daemons-socket-is-never-removed#unit-tests.a-daemon-that-loses-the-race-never-asks-for-the-address
  @Test func `a daemon that loses the race never asks for the address`() async throws {
    let root = try TemporaryRoot()
    let path = root.configuration
    let listener = MemoryListener()
    let stage = try DaemonStage(
      at: path,
      accepting: SocketAcceptor(at: SocketAddress(forConfigurationAt: path), over: listener),
    )
    await stage.lock.heldByALiveCowork(for: path)

    #expect(await stage.daemon.run() == .alreadyServed, "losing the race is success")

    #expect(await listener.takes.isEmpty, "nothing cleared and nothing bound")
  }

  // @use-case:end wire.address.a-live-daemons-socket-is-never-removed#unit-tests.a-daemon-that-loses-the-race-never-asks-for-the-address

  // @use-case:wire.address.a-live-daemons-socket-is-never-removed#unit-tests.a-daemon-that-wins-the-race-takes-the-address-exactly-once
  @Test func `a daemon that wins the race takes the address exactly once`() async throws {
    let root = try TemporaryRoot()
    let path = root.configuration
    let journal = DaemonJournal()
    let listener = MemoryListener(journal: journal)
    let stage = try DaemonStage(
      at: path,
      accepting: SocketAcceptor(at: SocketAddress(forConfigurationAt: path), over: listener),
    )

    let running = stage.start()
    await journal.reached("take")
    try #require(await journal.noted("take"))
    await stage.stop(running)

    #expect(await listener.takes.count == 1, "and only after the lock was its own")
  }

  // @use-case:end wire.address.a-live-daemons-socket-is-never-removed#unit-tests.a-daemon-that-wins-the-race-takes-the-address-exactly-once

  // @use-case:wire.address.a-live-daemons-socket-is-never-removed#unit-tests.a-real-serving-socket-survives-a-second-cowork-starting-on-it
  @Test func `a real serving socket survives a second cowork starting on it`() async throws {
    let root = try TemporaryRoot()
    let configuration = root.configuration
    let address = try SocketAddress(forConfigurationAt: configuration)

    let serving = UnixListener()
    try await serving.take(address)
    let locking: any Locking = FileLock()
    let held = try await locking.take(for: configuration)

    // A second cowork on the same configuration. It loses the lock, so it never
    // reaches the address — and the first one is still there afterwards.
    await #expect(throws: LockRefusal.self) {
      _ = try await locking.take(for: configuration)
    }

    #expect(connects(to: address.path), "the serving daemon's socket still accepts")
    await held.release()
    await serving.letGo()
  }
  // @use-case:end wire.address.a-live-daemons-socket-is-never-removed#unit-tests.a-real-serving-socket-survives-a-second-cowork-starting-on-it
}

// MARK: - Helpers

private extension ALiveDaemonsSocketIsNeverRemovedTests {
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
