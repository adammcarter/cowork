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
    case .needsProvisionedWorkspace: .refused("teardownNeedsProvisionedWorkspace")
    case .commandEmpty: .refused("teardownCommandEmpty")
    case .executableNotAbsolute: .refused("teardownExecutableNotAbsolute")
    case .unrepresentableArgument: .refused("unrepresentableArgument")
    case .argumentEntanglesWorkspace: .refused("teardownArgumentEntanglesWorkspace")
    case .endingNotTerminal: .refused("teardownEndingNotTerminal")
    case .endingUnknown: .refused("teardownEndingUnknown")
    case .endingDuplicated: .refused("teardownEndingDuplicated")
    case .endingsMustIncludeSucceeded: .refused("teardownEndingsMustIncludeSucceeded")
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
