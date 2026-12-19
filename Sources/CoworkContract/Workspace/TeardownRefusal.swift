import CoworkFailures

/// Why a teardown policy cannot run as written.
public enum TeardownRefusal: Error, Equatable, Sendable {
  case needsProvisionedWorkspace
  case commandEmpty
  case executableNotAbsolute
  case unrepresentableArgument
  case argumentEntanglesWorkspace
  case endingNotTerminal(String)
  case endingUnknown(String)
  case endingDuplicated(String)
  case endingsMustIncludeSucceeded
}

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#teardown-refusal-word
extension TeardownRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .needsProvisionedWorkspace: .refused("teardown.needs_provisioned_workspace")
    case .commandEmpty: .refused("teardown.command_empty")
    case .executableNotAbsolute: .refused("teardown.executable_not_absolute")
    case .unrepresentableArgument: .refused("teardown.unrepresentable_argument")
    case .argumentEntanglesWorkspace: .refused("teardown.argument_entangles_workspace")
    case .endingNotTerminal: .refused("teardown.ending_not_terminal")
    case .endingUnknown: .refused("teardown.ending_unknown")
    case .endingDuplicated: .refused("teardown.ending_duplicated")
    case .endingsMustIncludeSucceeded: .refused("teardown.endings_must_include_succeeded")
    }
  }

  public var detail: String? {
    switch self {
    case let .endingNotTerminal(text), let .endingUnknown(text), let .endingDuplicated(text): text
    default: nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#teardown-refusal-word
