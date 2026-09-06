import CoworkWire
import Foundation

/// One lock a `StubLock` has granted. Releasing hands it to the next taker,
/// and releasing twice is releasing once — the same rule the real one has to
/// keep, because a descriptor closed twice is one somebody else has since been
/// given.
public final class StubLockHold: LockHolding, @unchecked Sendable {
  public let path: String
  private let lock: StubLock
  private let journal: DaemonJournal?
  private let guarded = NSLock()
  private var releases = 0

  init(path: String, lock: StubLock, journal: DaemonJournal?) {
    self.path = path
    self.lock = lock
    self.journal = journal
  }

  public var released: Bool {
    guarded.withLock { releases > 0 }
  }

  public func release() async {
    let first: Bool = guarded.withLock {
      guard releases == 0 else { return false }
      releases += 1
      return true
    }
    guard first else { return }
    await lock.letGo(path)
    await journal?.note("unlock")
  }
}
