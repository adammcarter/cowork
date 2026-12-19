import CoworkDaemon
import Synchronization

/// Told what the daemon holds each time it changes, so a test waits for the
/// count it expects rather than polling `attachments.liveCount`.
public final class MockHeldObserver: HeldObserving, Sendable {
  private let count = Mutex(0)
  private let changes = Tally()

  public init() {}

  public func held(_ count: Int) {
    self.count.withLock { $0 = count }
    changes.add("changed")
  }

  /// How many dispatches the daemon last said it holds.
  public var holding: Int {
    count.withLock { $0 }
  }

  /// Returns true once the daemon holds exactly `count`, or false once the
  /// waiting test is cancelled first, as by its time limit.
  @discardableResult
  public func holds(exactly count: Int) async -> Bool {
    await changes.until("changed") { holding == count }
  }

  /// Returns true once `fact` holds, checked again each time what the daemon
  /// holds changes, or false once the waiting test is cancelled first.
  @discardableResult
  public func until(_ fact: () async -> Bool) async -> Bool {
    await changes.until("changed", fact)
  }
}
