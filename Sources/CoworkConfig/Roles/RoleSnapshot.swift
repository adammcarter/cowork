public struct RoleSnapshot: Codable, Sendable {
  public let roles: [RoleTemplate]
  public let warnings: [String]
}
