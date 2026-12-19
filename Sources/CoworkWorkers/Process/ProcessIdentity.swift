import CoworkContract
import CoworkRecords

/// What the kernel can say about one live process, beyond its number.
///
/// A pid is a number the kernel reuses; `started` is what tells this dispatch's
/// process apart from whatever wears that number later. The comparison is
/// exact — the raw seconds/microseconds pair IS the identity check.
public struct ProcessIdentity: Equatable, Sendable {
  public let started: ProcessStartTime
  public let group: Int32

  public init(started: ProcessStartTime, group: Int32) {
    self.started = started
    self.group = group
  }
}
