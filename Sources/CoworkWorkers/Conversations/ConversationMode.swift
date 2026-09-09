/// Explicit retained-stdin framing; absent on one-shot requests.
public enum ConversationMode: String, Codable, Sendable {
  case streamJSON
}
