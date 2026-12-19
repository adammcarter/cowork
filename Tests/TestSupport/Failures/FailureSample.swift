import CoworkFailures

/// One case of a failure type, built.
public struct FailureSample: Sendable {
  /// The case it was asked to be.
  public let caseName: String
  public let failure: any FailureNaming
  /// The case `kind(of:)` reads back from the value.
  public let readBack: String

  public init(
    caseName: String,
    failure: any FailureNaming,
    readBack: String,
  ) {
    self.caseName = caseName
    self.failure = failure
    self.readBack = readBack
  }
}
