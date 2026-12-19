import CoworkFailures

/// Failure lines kept in memory, in the order they were reported: the real
/// reporter, with a list where stderr would be.
public actor MemoryFailureReporter: FailureReporting {
  public private(set) var lines: [String] = []

  public init() {}

  public func report(_ failure: any FailureNaming) {
    lines.append(FailureLine.of(failure))
  }
}
