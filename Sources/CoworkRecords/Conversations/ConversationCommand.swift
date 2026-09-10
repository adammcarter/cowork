public enum ConversationCommand: Codable, Equatable, Sendable {
  case declare(DeclaredOutcome)
  case ask(String)
  case answer(number: Int, text: String)
  case message(String)
  /// A denial the worker's own stream reported: which tool, and why. Never
  /// composed from an exit status.
  case denied(tool: String, reason: String)
  case inputFailed
  case begin
  case awaitTurn(Int)
  case reply(expected: Int, text: String)
  case finish(expected: Int)

  public func validate() throws(ConversationFailure) {
    switch self {
    case let .ask(text), let .message(text): try Self.text(text)
    case let .denied(tool, reason):
      try Self.text(tool)
      try Self.text(reason)
    case let .answer(number, text), let .reply(number, text):
      try Self.number(number)
      try Self.text(text)
    case let .awaitTurn(number), let .finish(number): try Self.number(number)
    case let .declare(report): try report.validate()
    case .begin, .inputFailed: break
    }
  }

  private static func text(_ text: String) throws(ConversationFailure) {
    guard text.utf8.count <= 65536, !text.contains("\u{0}") else { throw .invalidInput }
  }

  private static func number(_ number: Int) throws(ConversationFailure) {
    guard number > 0, number < Int.max else { throw .invalidInput }
  }
}
