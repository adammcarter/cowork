import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#configuration-fault-word
extension ConfigurationFault: FailureNaming {
  public var word: FailureWord {
    .fault("configuration.unloadable")
  }

  public var detail: String? {
    "\(path): \(reason)"
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#configuration-fault-word
