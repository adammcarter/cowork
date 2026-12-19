import CoworkContract

/// What one probe came back with.
public enum EndpointReach: Equatable, Sendable {
  /// Something answered. The status is carried verbatim, 3xx and 401 included.
  case answered(status: Int)
  /// Nothing answered, and this is as far as it got.
  case stopped(EndpointStop)
}
