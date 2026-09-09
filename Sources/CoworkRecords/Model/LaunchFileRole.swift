/// What a launch wrote a file FOR. The standing carrier is distinguished
/// because settlement owes a word about it, and a successor reconciling a
/// manifest after a restart has only the record to read it from.
public enum LaunchFileRole: String, Codable, Sendable, Equatable {
  case standing
  case ordinary
}
