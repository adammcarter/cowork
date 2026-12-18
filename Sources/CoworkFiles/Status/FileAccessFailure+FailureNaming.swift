import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#file-access-failure-word
extension FileAccessFailure: FailureNaming {
  public var word: FailureWord {
    .fault("file.refused")
  }

  public var detail: String? {
    "\(path): \(reason)"
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#file-access-failure-word
