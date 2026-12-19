import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#session-driver-failure-word
extension SessionDriverFailure: FailureNaming {
  package var word: FailureWord {
    switch self {
    case .journalUnavailable: .fault("session.journal_unavailable")
    case .journalOversized: .fault("session.journal_oversized")
    case .frameOversized: .fault("session.frame_oversized")
    case .invalidFrame: .fault("session.invalid_frame")
    case .incompatibleVersion: .fault("session.acp_version")
    case .invalidSession: .fault("session.acp_session")
    case .remoteError: .fault("session.acp_error")
    case .inputUnavailable: .fault("session.input_unavailable")
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#session-driver-failure-word
