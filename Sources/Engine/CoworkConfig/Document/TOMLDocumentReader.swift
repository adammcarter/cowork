import TOML

/// The TOML library, adopted. The only file in the package that imports it.
public struct TOMLDocumentReader: DocumentReading {
  public init() {}

  public func read(_ text: String) throws(Malformed) -> [String: ConfigValue] {
    do {
      return try TOMLDecoder().decode([String: ConfigValue].self, from: text)
    } catch {
      throw .notTOML("\(error)")
    }
  }
}
