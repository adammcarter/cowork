import CoworkFailures

// @use-case:binary.commands.declared-command-inventory#command-line-refusal-word
/// What a command refuses before it reaches the daemon.
public enum CommandLineRefusal: Error, Equatable, FailureNaming {
  /// A path given was empty or held a NUL.
  case pathInvalid
  /// The daemon did not answer with this session's roles.
  case rolesUnavailable

  public var word: FailureWord {
    switch self {
    case .pathInvalid: .refused("path.invalid")
    case .rolesUnavailable: .fault("roles.unavailable")
    }
  }
}

// @use-case:end binary.commands.declared-command-inventory#command-line-refusal-word
