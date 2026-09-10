/// What a worker→parent message is.
///
/// A note is anything the worker chose to say. A denial is something its own
/// stream reported being refused — a different fact, with a different reader,
/// so it keeps its own word rather than arriving as prose a caller has to
/// pattern-match.
public enum ConversationMessageKind: String, Codable, Equatable, Sendable {
  case note
  case denied
}
