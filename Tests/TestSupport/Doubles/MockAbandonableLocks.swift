import CoworkDaemon
import CoworkTransport

/// Real kernel locks whose owner can disappear at a test's crash boundary.
public actor MockAbandonableLocks: Locking {
  private var held: [any LockHolding] = []

  public init() {}

  public func take(for configurationPath: String) async throws(LockRefusal) -> any LockHolding {
    let claim = try FileLock().take(for: configurationPath)
    held.append(claim)
    return claim
  }

  public func takeOwnership(at path: String) async throws(LockRefusal) -> any LockHolding {
    try await take(for: path)
  }

  public func abandon() async {
    let snapshot = held
    held = []
    for claim in snapshot {
      await claim.release()
    }
  }
}
