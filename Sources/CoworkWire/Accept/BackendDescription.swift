/// Public capability facts, never credentials, environment values or command arguments.
public struct BackendDescription: Codable, Sendable {
  public let id: String
  public let kind: String
  public let model: String
  public let effort: Bool
  public let toolServers: Bool
  public let modelListing: Bool
  public init(
    id: String,
    kind: String,
    model: String,
    effort: Bool,
    toolServers: Bool,
    modelListing: Bool,
  ) {
    self.id = id
    self.kind = kind
    self.model = model
    self.effort = effort
    self.toolServers = toolServers
    self.modelListing = modelListing
  }
}
