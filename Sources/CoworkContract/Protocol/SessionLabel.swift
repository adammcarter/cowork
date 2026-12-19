/// WHAT MAY STAND AS A SESSION'S LABEL, read from a variable the configuration
/// names.
///
/// The label files work and names it back to a person, so a value that could
/// not be read back as one line, or that would swamp every answer naming it, is
/// passed over for the next name rather than trimmed into something the host
/// never said.
public enum SessionLabel {
  static let maximumBytes = 256

  /// The value of the first name the environment states usably, in the order
  /// the configuration lists them.
  public static func first(of names: [String], in environment: [String: String]) -> String? {
    // @use-case:wire.hello.lineage-is-the-first-configured-name-the-session-states#the-first-usable-name
    names.lazy.compactMap { usable(environment[$0]) }.first
    // @use-case:end wire.hello.lineage-is-the-first-configured-name-the-session-states#the-first-usable-name
  }

  static func usable(_ value: String?) -> String? {
    guard let value, !value.isEmpty, value.utf8.count <= maximumBytes,
          !value.unicodeScalars.contains(where: \.properties.generalCategory.isControl)
    else { return nil }
    return value
  }
}

private extension Unicode.GeneralCategory {
  var isControl: Bool {
    self == .control || self == .format || self == .lineSeparator
      || self == .paragraphSeparator
  }
}
