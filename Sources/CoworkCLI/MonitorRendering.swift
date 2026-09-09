public struct MonitorRendering: Sendable {
  public let include: String
  public let json: Bool
  public init(include: String, json: Bool) {
    self.include = include
    self.json = json
  }
}
