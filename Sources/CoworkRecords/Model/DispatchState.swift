/// Where a dispatch is in its life. Three states have a future — queued,
/// launching and running — and every other is an ending and is final.
public enum DispatchState: String, Equatable, Sendable, Codable, CaseIterable {
  /// Written down, and nothing has been handed the task.
  case queued
  /// A launch is authorised and nobody knows yet what came of the spawn.
  case launching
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
    switch self {
    case .queued, .launching, .running: false
    default: true
    }
  }

  /// The endings a launch window may reach. The other three would attest a
  /// worker cowork never registered.
  public static let endingsFromLaunching: Set<DispatchState> = [.failed, .cancelled, .timedOut]

  /// Whether a record in this state may move to `next`.
  public func mayBecome(_ next: DispatchState) -> Bool {
    switch self {
    case .queued: next != .queued
    case .launching: next == .running || Self.endingsFromLaunching.contains(next)
    case .running: next.isEnding
    default: false
    }
  }
}
