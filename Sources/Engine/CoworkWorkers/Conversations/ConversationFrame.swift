import Foundation

public struct ConversationFrame: Codable, Equatable, Sendable {
  public let turn: Int
  public let message: String

  public init(turn: Int, message: String) {
    self.turn = turn
    self.message = message
  }

  /// Stable legacy framing, one JSON object and one newline, with text preserved exactly.
  public func bytes() throws(InputFailure) -> Data {
    guard turn > 0, turn < Int.max, message.utf8.count <= 65536,
          !message.contains("\u{0}") else { throw .failed }
    do {
      let text = try JSONEncoder().encode(message)
      var data = Data("{\"turn\":\(turn),\"message\":".utf8)
      data.append(text)
      data.append(contentsOf: [125, 10])
      return data
    } catch { throw .failed }
  }
}
