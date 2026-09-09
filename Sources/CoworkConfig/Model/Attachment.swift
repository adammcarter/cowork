/// Whether a worker dies with the session that started it.
public enum Attachment: String, Equatable, Sendable, Codable {
  case attached
  case detached
}
