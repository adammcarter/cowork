/// One thing a worker has stopped to ask its caller.
///
/// Carried whole by the wait that a question releases, so the caller learns what
/// is wanted from the same call that told it to stop waiting — rather than
/// having to go and ask a second question to find out why the first one came
/// back.
public struct Question: Codable, Equatable, Sendable {
  /// Which question this is, so an answer can name the one it answers. A worker
  /// may ask more than once and the answers may not come back in order.
  public let number: Int
  /// What the worker asked, in its own words.
  public let text: String

  public init(number: Int, text: String) {
    self.number = number
    self.text = text
  }
}
