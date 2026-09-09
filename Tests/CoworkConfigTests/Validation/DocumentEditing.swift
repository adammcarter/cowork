@testable import CoworkConfig

/// Editing a document at a dotted path, for the tests that break one thing at a time.
extension [String: ConfigValue] {
  /// Sets a (possibly dotted) key inside the table at `tablePath`.
  mutating func setting(_ segments: [String], to value: ConfigValue, in tablePath: String) {
    let route = tablePath.split(separator: ".").map(String.init) + segments
    self = Self.updated(self, route: route[...], to: value)
  }

  /// Removes a (possibly dotted) key from the table at `tablePath`.
  mutating func removingKey(_ key: any KeyDescribing, from tablePath: String) {
    let route = tablePath.split(separator: ".").map(String.init)
      + key.name.split(separator: ".").map(String.init)
    self = Self.updated(self, route: route[...], to: nil)
  }

  private static func updated(
    _ table: [String: ConfigValue], route: ArraySlice<String>, to value: ConfigValue?,
  ) -> [String: ConfigValue] {
    var copy = table
    guard let head = route.first else { return copy }
    if route.count == 1 {
      copy[head] = value
      return copy
    }
    let nested = copy[head]?.table ?? [:]
    copy[head] = .table(updated(nested, route: route.dropFirst(), to: value))
    return copy
  }
}
