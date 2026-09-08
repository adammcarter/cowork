/// A retained live worker input. Sending proves a pipe write, never worker consumption.
public protocol ConversationInput: Sendable {
  func send(_ frame: ConversationFrame) async throws(InputFailure)
  func closeInput() async
}
