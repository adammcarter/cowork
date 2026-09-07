/// The one thing that makes "one cowork per configuration file" true.
///
/// A socket file is not a lock: an abandoned one from a daemon that crashed
/// looks exactly like a live one, and two coworks starting at the same moment
/// both find nothing there. So the lock is its own thing, taken before anything
/// expensive and before the socket exists, and held while the daemon accepts
/// sessions. Everything the daemon does afterwards is done knowing nothing else is
/// serving this configuration.
public protocol Locking: Sendable {
  /// Takes the lock for one configuration file, or says somebody else already
  /// has it. A lock left behind by a holder that is gone is granted rather than
  /// respected: litter must not lock a user out of their own machine forever.
  /// A serving or draining ownership marker under a records root.
  func takeOwnership(at path: String) async throws(LockRefusal) -> any LockHolding
  func take(for configurationPath: String) async throws(LockRefusal) -> any LockHolding
}

public extension Locking {
  func takeOwnership(at path: String) async throws(LockRefusal) -> any LockHolding {
    try await take(for: path)
  }
}
