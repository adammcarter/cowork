/// A lock held. Released when the holder lets it go, and by the holder's death.
public protocol LockHolding: Sendable {
  /// Where the lock is, so a person can find it.
  var path: String { get }
  /// Hands it to the next taker. Releasing twice is releasing once.
  func release() async
}
