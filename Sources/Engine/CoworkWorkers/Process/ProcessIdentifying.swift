import CoworkRecords

/// A pid alone is reusable; its kernel start time identifies this lifetime.
public protocol ProcessIdentifying: Sendable {
  func startTime(of pid: Int32) async -> ProcessStartTime?
}
