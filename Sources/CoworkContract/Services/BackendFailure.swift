/// Closed diagnostics. Never add process output, paths, URLs or credential source errors here.
public enum BackendFailure: String, Error, Codable, Sendable {
  case unknownBackend = "backend.unknown"
  case modelsUnavailable = "backend.models_unavailable"
  case proofUnavailable = "backend.proof_unavailable"
  case credentialUnavailable = "credential_unavailable"
  case credentialSource = "credential_source"
  case malformedBody = "malformed_body"
  case incompleteListing = "incomplete_listing"
  case responseTooLarge = "response_too_large"
  case timeout
  case cancelled
  case notStarted = "not_started"
  case noAnswer = "no_answer"
  case commandFailed = "command_failed"
  case httpError = "http_error"
  case invalidEndpoint = "invalid_endpoint"
  case workspaceFailed = "workspace_failed"
  case cleanupFailed = "cleanup_failed"
}
