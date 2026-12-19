import CoworkFailures

// @use-case:binary.commands.declared-command-inventory#command-line-refusal-word
/// What a command refuses before it reaches the daemon.
public enum CommandLineRefusal: Error, Equatable, FailureNaming {
  /// A path given was empty or held a NUL.
  case pathInvalid

  public var word: FailureWord {
    switch self {
    case .pathInvalid: .refused("path.invalid")
    }
  }
}

// @use-case:end binary.commands.declared-command-inventory#command-line-refusal-word
