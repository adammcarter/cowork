/// What one line turned out to be: a message, or a refusal by name.
///
/// A refusal is a VALUE rather than a thrown error because the reader does not
/// stop for one: the next line on the same connection is the next message.
public enum Framed: Equatable, Sendable {
  case message(String)
  case refused(FramingRefusal)
}
