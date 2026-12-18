import CoworkToolKit

/// Stands in for the caller a session tells "still alive": it keeps every
/// report, in order.
public actor MockProgressReporter: ProgressReporting {
  public private(set) var reports: [String] = []

  public init() {}

  public func report(_ message: String) {
    reports.append(message)
  }
}
