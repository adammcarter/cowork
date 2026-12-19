/// Where the file on disk stands against the one an attached session was
/// built from.
public enum ConfigurationStanding: String, Codable, Sendable {
  /// The file holds the bytes the session was built from.
  case current
  /// The file has changed since the session attached and the new one loads:
  /// it applies when the session reconnects.
  case stale
  /// The file has changed and will not load. Said as today: by the next
  /// session that attaches, as configuration.unloadable.
  case unloadable
  /// The file could not be read to compare. A check that was not made is not
  /// a passing check, and it is not a reason to say anything either.
  case unknown
}
