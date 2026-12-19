import CoworkDaemon
import CoworkTransport

/// One lock a `MockLock` has granted. Releasing hands it to the next taker,
/// and releasing twice is releasing once — the same rule the real one has to
/// keep, because a descriptor closed twice is one somebody else has since been
/// given.
public actor MockLockHold: LockHolding {
  public nonisolated let path: String
  private let lock: MockLock
  private let journal: DaemonJournal?
  private var releases = 0

  init(path: String, lock: MockLock, journal: DaemonJournal?) {
    self.path = path
    self.lock = lock
    self.journal = journal
  }

  public var released: Bool {
    releases > 0
  }

  public func release() async {
    guard releases == 0 else { return }
    releases += 1
    await lock.letGo(path)
    await journal?.note("unlock")
  }
}
