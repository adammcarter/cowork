import CoworkFailures

/// Why a conversation's session could not be readied before its spawn.
public enum SessionStartRefusal: Error, Equatable, Sendable {
  case journalDirectoryUnavailable
  case journalUnavailable
  case acpInitialization
}

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#session-start-refusal-word
extension SessionStartRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .journalDirectoryUnavailable: .fault("session.journal_directory_unavailable")
    case .journalUnavailable: .fault("session.journal_unavailable")
    case .acpInitialization: .fault("session.acp_initialization")
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#session-start-refusal-word
