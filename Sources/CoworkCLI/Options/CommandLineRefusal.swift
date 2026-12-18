import CoworkFailures

// @use-case:binary.surface2.legacy-history#command-line-refusal-word
/// What a command refuses before it reaches the daemon.
public enum CommandLineRefusal: Error, Equatable, FailureNaming {
  /// A path given was empty or held a NUL.
  case pathInvalid
  /// The daemon did not answer with this session's roles.
  case rolesUnavailable
  /// A worker session was started with no dispatch named in its environment.
  case workerUnnamed

  public var word: FailureWord {
    switch self {
    case .pathInvalid: .refused("path.invalid")
    case .rolesUnavailable: .fault("roles.unavailable")
    case .workerUnnamed: .refused("worker.identity_missing")
    }
  }

  public var detail: String? {
    guard case .workerUnnamed = self else { return nil }
    return "COWORK_DISPATCH_ID is not set"
  }
}

// @use-case:end binary.surface2.legacy-history#command-line-refusal-word
