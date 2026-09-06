/// The one thing that makes "one cowork per configuration file" true.
///
/// A socket file is not a lock: an abandoned one from a daemon that crashed
/// looks exactly like a live one, and two coworks starting at the same moment
/// both find nothing there. So the lock is its own thing, taken before anything
/// expensive and before the socket exists, and held for the daemon's whole
/// life. Everything the daemon does afterwards is done knowing nothing else is
/// serving this configuration.
public protocol Locking: Sendable {
  /// Takes the lock for one configuration file, or says somebody else already
  /// has it. A lock left behind by a holder that is gone is granted rather than
  /// respected: litter must not lock a user out of their own machine forever.
  func take(for configurationPath: String) async throws(LockRefusal) -> any LockHolding
}

/// A lock held. Released when the holder lets it go, and by the holder's death.
public protocol LockHolding: Sendable {
  /// Where the lock is, so a person can find it.
  var path: String { get }
  /// Hands it to the next taker. Releasing twice is releasing once.
  func release() async
}
