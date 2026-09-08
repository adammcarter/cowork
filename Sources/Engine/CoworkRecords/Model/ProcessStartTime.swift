/// The kernel process birth timestamp, kept losslessly rather than rounded through Date.
public struct ProcessStartTime: Codable, Equatable, Sendable {
  public let seconds: UInt64
  public let microseconds: UInt64

  public init(seconds: UInt64, microseconds: UInt64) {
    self.seconds = seconds
    self.microseconds = microseconds
  }
}
