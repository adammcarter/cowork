public struct DeclaredDeliverable: Codable, Equatable, Sendable {
  public let name: String
  public let detail: String
  public init(name: String, detail: String) {
    self.name = name
    self.detail = detail
  }
}
