/// Where a dispatch is in its life. Running is the only state with a future;
/// every other is an ending and is final.
public enum DispatchState: String, Equatable, Sendable, Codable, CaseIterable {
  case running
  case succeeded
  case failed
  case needsInput = "needs_input"
  case blocked
  case cancelled
  case timedOut = "timed_out"
  /// The cowork that owned the worker went away and nobody adopted it.
  case orphaned
  /// The persisted process identity is no longer ours to observe or signal.
  case lost

  public var isEnding: Bool {
    self != .running
  }

  /// Whether a record in this state may move to `next`.
  public func mayBecome(_ next: DispatchState) -> Bool {
    self == .running && next != .running
  }
}
