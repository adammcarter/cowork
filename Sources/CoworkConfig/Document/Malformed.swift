/// The text is not a configuration file at all. Said before any key is judged,
/// because a file that cannot be read has no keys to refuse.
public enum Malformed: Error, Equatable, Sendable {
  /// Not TOML, or TOML holding a value kind no key takes. The reader's own
  /// words follow, because they point at the line.
  case notTOML(String)
}
