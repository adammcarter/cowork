/// Whether a worker dies with the session that started it.
public enum Attachment: String, Equatable, Sendable {
  case attached
  case detached
}
