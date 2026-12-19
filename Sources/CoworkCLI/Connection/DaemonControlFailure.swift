import CoworkFailures

// @use-case:binary.daemon.safe-status-and-stop#control-failure-word
/// Why status or stop could not reach, prove or signal the daemon.
public enum DaemonControlFailure: Error, Equatable, FailureNaming {
  /// The daemon was signalled and was still there when the wait ran out.
  case stopTimedOut
  /// No socket could be made; the errno.
  case socketUnavailable(Int32)
  /// The daemon's socket refused the connection; the path and the errno.
  case connectFailed(path: String, errno: Int32)
  /// The socket's peer could not be named.
  case peerUnidentified
  /// The socket's peer is not this user's process, or could not be read.
  case identityUnverified
  /// The daemon could not be signalled; the errno.
  case signalFailed(Int32)

  public var word: FailureWord {
    switch self {
    case .stopTimedOut: .fault("daemon.stop_timed_out")
    case .socketUnavailable: .fault("socket.unavailable")
    case .connectFailed: .fault("socket.connect_failed")
    case .peerUnidentified: .fault("daemon.peer_unidentified")
    case .identityUnverified: .fault("daemon.identity_unverified")
    case .signalFailed: .fault("daemon.signal_failed")
    }
  }

  public var detail: String? {
    switch self {
    case let .socketUnavailable(code), let .signalFailed(code): "errno \(code)"
    case let .connectFailed(path, code): "\(path): errno \(code)"
    case .stopTimedOut, .peerUnidentified, .identityUnverified: nil
    }
  }
}

// @use-case:end binary.daemon.safe-status-and-stop#control-failure-word
