public protocol RoleReading: Sendable {
  func read(directory: String, project: Bool) -> RoleSnapshot
}
