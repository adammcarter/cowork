/// Durable exchange facts; caller read marks and live input ownership are deliberately absent.
public struct ConversationJournal: Codable, Equatable, Sendable {
  public var questions: [QuestionExchange] = []
  public var messages: [ConversationMessage] = []
  public var turn = 0
  public var phase: ConversationPhase = .idle
  public var inputFailed = false

  public init() {}

  public var pending: QuestionExchange? {
    guard let last = questions.last, last.answer == nil else { return nil }
    return last
  }

  public mutating func apply(_ command: ConversationCommand) throws(ConversationFailure) {
    try command.validate()
    switch command {
    case .declare: break
    case let .ask(text): try ask(text)
    case let .answer(number, text): try answer(number, text)
    case let .message(text):
      guard messages.count < 4096 else { throw .capacity }
      messages.append(ConversationMessage(text: text))
    case let .denied(tool, reason):
      guard messages.count < 4096 else { throw .capacity }
      messages.append(.denial(tool: tool, reason: reason))
    case .inputFailed: inputFailed = true
    default: try applyTurn(command)
    }
  }

  private mutating func applyTurn(_ command: ConversationCommand) throws(ConversationFailure) {
    switch command {
    case .begin: try begin()
    case let .awaitTurn(expected): try awaitTurn(expected)
    case let .reply(expected, _):
      try claim(expected)
      guard turn < Int.max - 1 else { throw .capacity }
      turn += 1
      phase = .running
    case let .finish(expected):
      try claim(expected)
      phase = .closing
    default: break
    }
  }

  private mutating func begin() throws(ConversationFailure) {
    guard phase == .idle else { throw .alreadyStarted }
    turn = 1
    phase = .running
  }

  private mutating func awaitTurn(_ expected: Int) throws(ConversationFailure) {
    guard phase == .running else { throw .notConversation }
    guard expected == turn else { throw .wrongTurn }
    phase = .awaiting
  }

  private mutating func ask(_ text: String) throws(ConversationFailure) {
    if let pending {
      guard pending.text == text else { throw .pendingQuestion }
      return
    }
    guard questions.count < 4096 else { throw .capacity }
    questions.append(QuestionExchange(number: questions.count + 1, text: text))
  }

  private mutating func answer(_ number: Int, _ text: String) throws(ConversationFailure) {
    guard let pending else { throw .notAsking }
    guard pending.number == number else { throw .wrongQuestion }
    questions[questions.count - 1].answer = text
  }

  private func claim(_ expected: Int) throws(ConversationFailure) {
    guard phase != .idle else { throw .notConversation }
    guard phase == .awaiting else { throw .notAwaiting }
    guard turn == expected else { throw .wrongTurn }
  }
}
