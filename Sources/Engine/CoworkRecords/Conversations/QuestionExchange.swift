public struct QuestionExchange: Codable, Equatable, Sendable {
  public let number: Int
  public let text: String
  public var answer: String?

  public init(number: Int, text: String, answer: String? = nil) {
    self.number = number
    self.text = text
    self.answer = answer
  }
}
