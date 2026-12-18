import CoworkFailures

// @use-case:binary.connection.starts-once-and-retries#start-failure-word
/// Why a session found no daemon to attach to.
public enum DaemonStartFailure: Error, Equatable, FailureNaming {
  /// The daemon this session started exited with this status before serving.
  case exited(Int32)
  /// No daemon became available within the attempts allowed.
  case unavailable
  /// The detached daemon could not be spawned; the errno.
  case spawnFailed(Int32)
  /// The daemon's directory or log could not be readied; the system's words.
  case startupFailed(String)
  /// This process could not say which executable it is, so has none to start.
  case executableUnknown

  public var word: FailureWord {
    switch self {
    case .exited: .fault("daemon.start_failed")
    case .unavailable: .fault("daemon.unavailable")
    case .spawnFailed: .fault("daemon.spawn_failed")
    case .startupFailed: .fault("daemon.startup_failed")
    case .executableUnknown: .fault("daemon.executable_unknown")
    }
  }

  public var detail: String? {
    switch self {
    case let .exited(status): "exit \(status); run cowork serve to see its reason"
    case let .spawnFailed(code): "errno \(code)"
    case let .startupFailed(text): text
    case .unavailable, .executableUnknown: nil
    }
  }
}

// @use-case:end binary.connection.starts-once-and-retries#start-failure-word
