/// A fake a test can wait on without a clock: it moves `changes` after every
/// change a test might be waiting for, and `until` looks again each time it
/// does.
public protocol Changing: Actor {
  /// Moved, under the key `"changed"`, after each change to what a test reads.
  nonisolated var changes: Tally { get }
}

public extension Changing {
  /// Returns true once `condition` holds of this fake, or false once the
  /// waiting test is cancelled first, as by its time limit.
  @discardableResult
  nonisolated func until(
    _ condition: @escaping @Sendable (isolated Self) -> Bool,
  ) async -> Bool {
    await changes.until("changed") { await self.holds(condition) }
  }

  /// Whether `condition` holds now, read on the fake's own isolation.
  func holds(_ condition: @Sendable (isolated Self) -> Bool) -> Bool {
    condition(self)
  }
}
