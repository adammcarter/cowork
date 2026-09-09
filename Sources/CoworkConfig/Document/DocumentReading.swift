/// Turns the text of a configuration file into a value tree, or refuses it as
/// not being one.
///
/// The library that parses TOML sits behind this and nowhere else. A test that
/// needs a document builds a `ConfigValue` tree directly and never reads text.
public protocol DocumentReading: Sendable {
  func read(_ text: String) throws(Malformed) -> [String: ConfigValue]
}
