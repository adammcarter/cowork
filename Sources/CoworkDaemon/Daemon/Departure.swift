import CoworkFailures
import CoworkTransport

/// How a daemon went. Only one of these is a failure.
public enum Departure: Equatable, Sendable {
  /// Somebody else is already serving this configuration. It is what whoever
  /// started this cowork wanted, so there is nothing to print and nothing to
  /// exit non-zero over.
  case alreadyServed
  /// Drained and went, because something retired it. Graceful: it waited for
  /// the last worker, however late that was.
  case retired(String)
  /// Stopped: reserved launches resolved; explicit detached workers remain running.
  /// Everything it held was given an ending before the drain sent signals.
  case stopped
  /// Startup or durable shutdown was refused. This is what to print and exit with.
  case refused(message: String, status: Int32)
}

// @use-case:binary.daemon.safe-status-and-stop#departure-line
public extension Departure {
  /// Refused for `failure`, said as its line: the word, the id it is about,
  /// and its detail escaped, the way every failure reaches the daemon's log.
  static func refused(_ failure: any FailureNaming, status: Int32) -> Departure {
    .refused(message: FailureLine.of(failure), status: status)
  }
}

// @use-case:end binary.daemon.safe-status-and-stop#departure-line
