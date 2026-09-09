/// One server a dispatch names, with the env entries it wants overridden.
public struct ToolServerRequest: Equatable, Sendable, Codable {
  public let name: String
  public let environment: [String: String]

  public init(name: String, environment: [String: String] = [:]) {
    self.name = name
    self.environment = environment
  }
}
