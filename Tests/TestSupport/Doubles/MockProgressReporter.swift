import CoworkContract
import CoworkToolKit

/// Stands in for the caller a session tells "still alive": it keeps every
/// report, in order.
public actor MockProgressReporter: ProgressReporting, Changing {
  public nonisolated let changes = Tally()
  public private(set) var reports: [String] = [] {
    didSet { changes.add("changed") }
  }

  public init() {}

  public func report(_ message: String) {
    reports.append(message)
  }
}
