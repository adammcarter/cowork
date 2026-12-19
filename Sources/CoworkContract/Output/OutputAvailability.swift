/// Which answer a read of one channel is serving. Having no bytes to serve
/// stays several different answers rather than collapsing into one: a caller
/// deciding whether to retry, to suspect the worker, or to accept the bytes are
/// gone needs to know which.
public enum OutputAvailability: String, Equatable, Sendable, Codable, CaseIterable {
  /// Bytes, with nothing knowingly lost.
  case available
  /// Bytes, with a prefix retention took.
  case truncated
  /// The channel reached its ending with nothing written.
  case empty
  /// The generation was removed by a sweep.
  case purged
  /// No capture evidence exists: the build that wrote this record kept none.
  case neverCaptured = "never_captured"
  /// The dispatch ended and nobody ever sealed what it said.
  case lostToCrash = "lost_to_crash"

  /// The one word every other answer is measured against.
  public var hasBytes: Bool {
    self == .available || self == .truncated
  }
}
