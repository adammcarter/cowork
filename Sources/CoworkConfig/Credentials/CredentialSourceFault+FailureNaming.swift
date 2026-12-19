import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#credential-source-fault-word
extension CredentialSourceFault: FailureNaming {
  public var word: FailureWord {
    .fault("credential_source")
  }

  public var detail: String? {
    switch self {
    case let .untrusted(path, reason): "\(path): \(reason)"
    case let .tooLarge(path, bytes, ceiling): "\(path): \(bytes) bytes, more than \(ceiling)"
    case let .unreadable(path, reason): "\(path): \(reason)"
    case let .malformed(path, line, fault): "\(path): line \(line): \(fault)"
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#credential-source-fault-word
