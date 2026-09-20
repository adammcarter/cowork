import CoworkDaemon
import CoworkTransport

/// `Locking` in memory, with the same rules as the file lock.
///
/// One holder at a time; a holder that lets go hands it to the next taker; and
/// LITTER — a lock file a cowork that died left behind — is granted rather than
/// respected, because that is exactly what an `flock` does when the last
/// descriptor holding it closes. A test presents either by name.
public actor MockLock: Locking {
  private var holders: Set<String> = []
  private var litter: Set<String> = []
  private var unopenable: Set<String> = []
  private let journal: DaemonJournal?
  /// Every configuration path this lock was asked for, in order.
  public private(set) var asked: [String] = []

  public init(journal: DaemonJournal? = nil) {
    self.journal = journal
  }

  /// A lock a cowork that is still running holds. The next taker is refused.
  public func heldByALiveCowork(for configurationPath: String) {
    holders.insert(DaemonPaths(configuration: configurationPath).lock)
  }

  /// A lock a cowork that died left behind. There is a file, and nobody is
  /// holding it: the next taker gets it.
  public func leftByADeadCowork(for configurationPath: String) {
    litter.insert(DaemonPaths(configuration: configurationPath).lock)
  }

  /// A lock that cannot be opened at all: no directory, or not ours.
  public func unreachable(for configurationPath: String) {
    unopenable.insert(DaemonPaths(configuration: configurationPath).lock)
  }

  public func take(for configurationPath: String) async throws(LockRefusal) -> any LockHolding {
    asked.append(configurationPath)
    await journal?.note("lock")
    return try acquire(configurationPath)
  }

  public func takeOwnership(at path: String) throws(LockRefusal) -> any LockHolding {
    try acquire(path)
  }

  private func acquire(_ configurationPath: String) throws(LockRefusal) -> any LockHolding {
    let path = DaemonPaths(configuration: configurationPath).lock
    guard !unopenable.contains(path) else {
      throw .unreachable(path: path, reason: "presented as unopenable")
    }
    guard !holders.contains(path) else { throw .alreadyServed(path) }
    litter.remove(path)
    holders.insert(path)
    return MockLockHold(path: path, lock: self, journal: journal)
  }

  /// Models process death: all kernel-owned locks disappear together.
  public func abandonAll() {
    holders = []
  }

  func letGo(_ path: String) {
    holders.remove(path)
  }
}
