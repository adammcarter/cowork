/// Names and caller overrides, never frozen executable recipes.
public struct StoredToolServer: Sendable, Codable, Equatable {
  public let name: String
  public let environment: [String: String]
  public init(name: String, environment: [String: String] = [:]) {
    self.name = name
    self.environment = environment
  }
}
