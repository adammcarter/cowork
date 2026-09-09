import CoworkTransport

// swiftlint:disable discouraged_optional_boolean
/// Public capability facts, never credentials, environment values or command arguments.
public struct BackendDescription: Codable, Sendable {
  public let available: Bool?
  public let availabilityEvidence: String?
  public let declaredServers: [String]?
  public let warnings: [String]?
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
    available: Bool? = nil,
    availabilityEvidence: String? = nil,
    declaredServers: [String]? = nil,
    warnings: [String]? = nil,
  ) {
    self.available = available
    self.availabilityEvidence = availabilityEvidence
    self.declaredServers = declaredServers
    self.warnings = warnings
    self.id = id
    self.kind = kind
    self.model = model
    self.effort = effort
    self.toolServers = toolServers
    self.modelListing = modelListing
  }
}

// swiftlint:enable discouraged_optional_boolean
