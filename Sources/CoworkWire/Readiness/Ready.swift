/// How a wait for a descriptor ended.
public enum Ready: Sendable, Equatable {
  /// The kernel says the descriptor can be read from, or written to, now.
  case ready
  /// Whoever owns the descriptor stopped waiting on it — let it go, or the
  /// task was cancelled. There is nothing to read and nothing more to wait for.
  case abandoned
}
