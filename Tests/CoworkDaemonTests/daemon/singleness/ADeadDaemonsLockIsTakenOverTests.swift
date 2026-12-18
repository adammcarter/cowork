import Darwin
import Foundation
import Testing
import TestSupport
@testable import CoworkDaemon
@testable import CoworkTransport

/// What every `Locking` adopter must do, proven on the real lock and on the
/// fake alike, so a daemon test that runs on the fake is proving something true
/// of a real one. The whole reason the lock is a lock rather than a file that
/// exists is that a file cannot tell a live holder from a dead one.
@Suite("daemon.singleness.a-dead-daemons-lock-is-taken-over")
struct ADeadDaemonsLockIsTakenOverTests {
  enum Adopter: CaseIterable, CustomTestStringConvertible {
    case real
    case fake

    var testDescription: String {
      "\(self)"
    }
  }

  // @use-case:daemon.singleness.a-dead-daemons-lock-is-taken-over#unit-tests.a-lock-a-cowork-that-died-left-behind-is-granted
  @Test(arguments: Adopter.allCases)
  func `a lock a cowork that died left behind is granted`(adopter: Adopter) async throws {
    let stage = try Stage(adopter)
    await stage.presentALockLeftByADeadCowork()

    let held = try await stage.locking.take(for: stage.path)

    #expect(held.path == DaemonPaths(configuration: stage.path).lock)
    await held.release()
  }

  // @use-case:end daemon.singleness.a-dead-daemons-lock-is-taken-over#unit-tests.a-lock-a-cowork-that-died-left-behind-is-granted

  // @use-case:daemon.singleness.a-dead-daemons-lock-is-taken-over#unit-tests.a-lock-a-live-cowork-holds-is-refused-as-already-served
  @Test(arguments: Adopter.allCases)
  func `a lock a live cowork holds is refused as already served`(adopter: Adopter) async throws {
    let stage = try Stage(adopter)
    let first = try await stage.presentALockALiveCoworkHolds()

    await #expect(throws: LockRefusal.alreadyServed(DaemonPaths(configuration: stage.path).lock)) {
      _ = try await stage.locking.take(for: stage.path)
    }
    await first.release()
  }

  // @use-case:end daemon.singleness.a-dead-daemons-lock-is-taken-over#unit-tests.a-lock-a-live-cowork-holds-is-refused-as-already-served

  // @use-case:daemon.singleness.a-dead-daemons-lock-is-taken-over#unit-tests.releasing-hands-the-lock-to-the-next-taker
  @Test(arguments: Adopter.allCases)
  func `releasing hands the lock to the next taker`(adopter: Adopter) async throws {
    let stage = try Stage(adopter)
    let first = try await stage.locking.take(for: stage.path)
    await first.release()
    // Twice, because a holder that closed twice would have released somebody
    // else's lock rather than its own.
    await first.release()

    let second = try await stage.locking.take(for: stage.path)
    #expect(second.path == first.path)
    await second.release()
  }
  // @use-case:end daemon.singleness.a-dead-daemons-lock-is-taken-over#unit-tests.releasing-hands-the-lock-to-the-next-taker
}

// MARK: - Helpers

private extension ADeadDaemonsLockIsTakenOverTests {
  struct Stage {
    let locking: any Locking
    let path: String
    private let adopter: Adopter
    private let root: TemporaryRoot

    init(_ adopter: Adopter) throws {
      self.adopter = adopter
      root = try TemporaryRoot()
      path = root.url.appending(path: "config.toml").path(percentEncoded: false)
      locking = adopter == .real ? FileLock() : MockLock()
    }

    /// Litter: the lock file is there and nobody holds it, which is what an
    /// `flock` leaves behind when the process holding it goes away.
    func presentALockLeftByADeadCowork() async {
      switch adopter {
      case .real:
        let paths = DaemonPaths(configuration: path)
        try? FileManager.default.createDirectory(
          at: URL(filePath: paths.directory),
          withIntermediateDirectories: true,
          attributes: [.posixPermissions: 0o700],
        )
        // What a dead holder leaves behind is the file with no lock on it:
        // flock lives on the open description and died with the process. The
        // fixture does not take a real flock itself, because a process forked
        // by a concurrent suite between open and close would inherit and keep
        // that lock, and this test would then wrongly see a live holder.
        let descriptor = open(paths.lock, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        close(descriptor)
      case .fake:
        await (locking as? MockLock)?.leftByADeadCowork(for: path)
      }
    }

    func presentALockALiveCoworkHolds() async throws -> any LockHolding {
      try await locking.take(for: path)
    }
  }
}
