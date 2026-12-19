import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#system-process-discovery-scan-failed-word
extension SystemProcessDiscovery.ScanFailed: FailureNaming {
  public var word: FailureWord {
    .fault("process.scan_failed")
  }

  public var detail: String? {
    "errno \(code)"
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#system-process-discovery-scan-failed-word
