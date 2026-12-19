import Synchronization

/// What happened on a wire, in the order it happened.
///
/// The rules that matter most on this wire are rules about ORDER — a message
/// written whole before the next begins, every wait for room inside the turn —
/// and order is not visible in the state of anything afterwards. A `Mutex`
/// rather than an actor so a note costs no suspension, which would change the
/// very interleaving being observed.
public final class WireJournal: Sendable {
  private let noted = Mutex<[String]>([])

  public init() {}

  public func note(_ what: String) {
    noted.withLock { $0.append(what) }
  }

  public var entries: [String] {
    noted.withLock { $0 }
  }

  /// Whether one thing happened before another. False when either never
  /// happened at all, so a rule cannot pass by nothing occurring.
  public func before(_ first: String, _ second: String) -> Bool {
    let seen = entries
    guard let earlier = seen.firstIndex(of: first),
          let later = seen.firstIndex(of: second) else { return false }
    return earlier < later
  }

  /// Whether every one of these happened, and only ever between the two
  /// bookends given. This is how "the wait for room happens inside the turn"
  /// is proved rather than assumed.
  public func always(_ what: Set<String>, between opening: String, and closing: String) -> Bool {
    var inside = false
    var sawOne = false
    for entry in entries {
      if entry == opening {
        inside = true
        continue
      }
      if entry == closing {
        inside = false
        continue
      }
      guard what.contains(entry) else { continue }
      sawOne = true
      if !inside {
        return false
      }
    }
    return sawOne
  }
}
