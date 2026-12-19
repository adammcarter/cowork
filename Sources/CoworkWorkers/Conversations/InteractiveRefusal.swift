import CoworkFailures

/// Why a row cannot hold a conversation the way it was asked to.
public enum InteractiveRefusal: Error, Equatable, Sendable {
  case noDriver
  case unsupportedDriver(String)
  case unknownDriver(String)
  case conflictingDriver(String)
  case resumeUnavailable
  case resumeOrToolServersUnsupported
}

public extension InteractiveRefusal {
  /// The driver this refusal names, where it names one: what a warning shows
  /// beside its word.
  var driver: String? {
    switch self {
    case let .unsupportedDriver(name), let .unknownDriver(name), let .conflictingDriver(name): name
    case .noDriver, .resumeUnavailable, .resumeOrToolServersUnsupported: nil
    }
  }
}

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#interactive-refusal-word
extension InteractiveRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .noDriver: .refused("interactive.no_driver")
    case .unsupportedDriver: .refused("interactive.unsupported_driver")
    case .unknownDriver: .refused("interactive.unknown_driver")
    case .conflictingDriver: .refused("interactive.conflicting_driver")
    case .resumeUnavailable: .refused("interactive.resume_unavailable")
    case .resumeOrToolServersUnsupported: .refused(
        "interactive.acp_resume_or_tool_servers_unsupported",
      )
    }
  }

  public var detail: String? {
    switch self {
    case let .unsupportedDriver(text), let .unknownDriver(text), let .conflictingDriver(text): text
    default: nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#interactive-refusal-word
