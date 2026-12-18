// @use-case:tools.rendering.no-failure-detail-reaches-the-client#about
/// A failure said about one dispatch or task: its own word and detail, with
/// that id as its subject, so the id goes wherever the word goes.
public struct FailureAbout: FailureNaming {
  public let failure: any FailureNaming
  public let subject: String?

  public init(
    _ failure: any FailureNaming,
    subject: String,
  ) {
    self.failure = failure
    self.subject = subject
  }

  public var word: FailureWord {
    failure.word
  }

  public var detail: String? {
    failure.detail
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#about
