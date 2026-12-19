/// Fills tokens in the values a row wrote, and never in its keys.
public protocol TokenFilling: Sendable {
  /// `text` with every known token replaced by its value, in one pass: a value
  /// that itself contains a token is inserted as it is and never filled again.
  func fill(_ text: String, with values: TokenValues) -> String
}

public extension TokenFilling {
  func fill(_ list: [String], with values: TokenValues) -> [String] {
    list.map { fill($0, with: values) }
  }

  /// Values are filled; keys are never touched.
  func fill(_ table: [String: String], with values: TokenValues) -> [String: String] {
    table.mapValues { fill($0, with: values) }
  }
}
