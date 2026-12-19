/// How a connection to a daemon ended.
public enum LinkEnd: Sendable, Equatable {
  /// With no word from the daemon: it died, was killed, or the wire broke.
  case lost
  /// After the daemon said it was leaving on purpose.
  case leftOnPurpose
}
