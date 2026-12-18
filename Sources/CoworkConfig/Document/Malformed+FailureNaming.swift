import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#malformed-word
extension Malformed: FailureNaming {
  public var word: FailureWord {
    .fault("configuration.not_toml")
  }

  public var detail: String? {
    switch self {
    case let .notTOML(said): said
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#malformed-word
