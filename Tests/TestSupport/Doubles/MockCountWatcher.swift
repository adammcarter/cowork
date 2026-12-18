import CoworkTransport
import Synchronization

/// Every value a transport count passed through, in order, and a wait for the
/// one a test is about.
///
/// Handed to a `Readiness`, a `DescriptorChannel` or a `WriteTurns` made for a
/// test, it stands in for the nobody who watches in a running daemon. A test
/// waits on it for a count to stand at a value instead of polling the count on
/// the wall clock, and reads the history to prove a count did NOT move between
/// two moments without sleeping through either of them.
public final class MockCountWatcher: CountWatching {
  private let seen = Mutex<[String: [Int]]>([:])
  private let changes = Tally()

  public init() {}

  package func counted(
    _ what: String,
    is value: Int,
  ) {
    seen.withLock { $0[what, default: []].append(value) }
    changes.add("changed")
  }

  /// Every value `what` was told to stand at, oldest first.
  public func history(of what: String) -> [Int] {
    seen.withLock { $0[what] ?? [] }
  }

  /// The value `what` stands at now; zero before it has ever moved.
  public func latest(_ what: String) -> Int {
    history(of: what).last ?? 0
  }

  /// Returns true once `condition` holds of what has been counted, or false
  /// once the waiting test is cancelled first, as by its time limit.
  @discardableResult
  public func until(_ condition: (MockCountWatcher) -> Bool) async -> Bool {
    await changes.until("changed") { condition(self) }
  }

  /// Returns true once `what` stands at `value`, or false once the waiting
  /// test is cancelled first, as by its time limit.
  @discardableResult
  public func until(
    _ what: String,
    is value: Int,
  ) async -> Bool {
    await changes.until("changed") { self.latest(what) == value }
  }
}
