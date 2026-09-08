public enum ConversationPhase: String, Codable, Equatable, Sendable {
  case idle
  case running
  case awaiting
  case closing
}
