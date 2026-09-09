/// The operator's stop, delivered as an event rather than as a death.
///
/// A bare stop signal kills the process outright with no Swift running, so
/// until this existed a daemon stopped by hand left every worker it held alive
/// with a record still reading running — reconciled hours later by whichever
/// cowork next swept the root, as owner loss. That was never a decision
/// anybody made. This is the seam that makes a stop something the daemon can
/// answer, and its whole job is to leave nothing running behind it.
public protocol SignalWatching: Sendable {
  /// Stops as they are delivered. Finishes when the watch is let go.
  func stops() async -> AsyncStream<Void>
}
