import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#backend-failure-word
extension BackendFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .unknownBackend: .refused("backend.unknown")
    case .modelsUnavailable: .fault("backend.models_unavailable")
    case .proofUnavailable: .fault("backend.proof_unavailable")
    case .credentialUnavailable: .fault("credential_unavailable")
    case .credentialSource: .fault("credential_source")
    case .malformedBody: .fault("malformed_body")
    case .incompleteListing: .fault("incomplete_listing")
    case .responseTooLarge: .fault("response_too_large")
    case .timeout: .fault("timeout")
    case .cancelled: .fault("cancelled")
    case .notStarted: .fault("not_started")
    case .noAnswer: .fault("no_answer")
    case .commandFailed: .fault("command_failed")
    case .httpError: .fault("http_error")
    case .invalidEndpoint: .fault("invalid_endpoint")
    case .workspaceFailed: .fault("workspace_failed")
    case .cleanupFailed: .fault("cleanup_failed")
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#backend-failure-word
