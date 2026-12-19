import TOML

/// The TOML library, adopted. The only file in the package that imports it.
public struct TOMLDocumentReader: DocumentReading {
  public init() {}

  public func read(_ text: String) throws(Malformed) -> [String: ConfigValue] {
    // Depth is judged before the parser runs: the parser recurses, and a
    // hostile file could otherwise take the process down rather than be refused.
    try NestingGuard.check(text)
    // Damaged bytes are refused before the parser too, for the same reason.
    try ReplacementGuard.check(text)
    do {
      return try TOMLDecoder().decode([String: ConfigValue].self, from: text)
    } catch {
      throw .notTOML("\(error)")
    }
  }
}
