import Foundation

/// What happened on a wire, in the order it happened, WITHOUT an await.
///
/// The rules that matter most on this wire are rules about order — a message
/// written whole before the next begins, every blocking wait inside the
/// serialiser — and the calls that carry them are deliberately synchronous and
/// blocking. An actor journal cannot be reached from inside one of those
/// without suspending, which would change the very thing being observed.
public final class WireJournal: @unchecked Sendable {
  private let guarded = NSLock()
  private var noted: [String] = []

  public init() {}

  public func note(_ what: String) {
    guarded.withLock { noted.append(what) }
  }

  public var entries: [String] {
    guarded.withLock { noted }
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
  /// bookends given. This is how "the blocking wait happens inside the
  /// serialiser" is proved rather than assumed.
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
