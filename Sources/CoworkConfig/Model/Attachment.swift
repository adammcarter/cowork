/// Whether a worker dies with the session that started it.
public enum Attachment: String, Equatable, Sendable, Codable, CaseIterable {
  case attached
  case detached
}
