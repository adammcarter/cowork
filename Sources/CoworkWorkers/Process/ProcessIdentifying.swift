import CoworkContract
import CoworkRecords

/// A pid alone is reusable; its kernel start time identifies this lifetime.
public protocol ProcessIdentifying: Sendable {
  func startTime(of pid: Int32) async -> ProcessStartTime?
  /// Whether no process holds `pid` at all. False when that cannot be told:
  /// a pid that may not be asked about is no proof that its process is gone.
  func isAbsent(_ pid: Int32) async -> Bool
}

public extension ProcessIdentifying {
  /// Nothing is proven absent unless an adopter can say so.
  func isAbsent(_: Int32) async -> Bool {
    false
  }
}
