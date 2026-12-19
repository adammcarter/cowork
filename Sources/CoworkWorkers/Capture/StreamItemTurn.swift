import Foundation

/// Item streams declare a turn result separately from their last agent message.
/// Keep only one bounded message and one failure, never the transcript.
struct StreamItemTurn: Sendable {
  private var message: String?
  private var failure: StreamResult?
  private var completed = false

  mutating func consume(_ object: [String: Any]) -> StreamResult? {
    switch object["type"] as? String {
    case "turn.started":
      message = nil
      failure = nil
      completed = false
      return nil
    case "item.completed":
      guard !completed, let item = object["item"] as? [String: Any],
            let type = item["type"] as? String else { return nil }
      if type == "agent_message" {
        if let text = item["text"] as? String {
          message = text
        }
      } else if type == "error" || type.hasPrefix("error_") || type.hasSuffix("_error") {
        failure = declaredFailure(item)
      }
      return failure
    case "turn.failed", "error":
      failure = declaredFailure(object)
      return failure
    case "turn.completed":
      completed = true
      return failure ?? StreamResult(isError: false, answer: message ?? "")
    default:
      return nil
    }
  }

  private func declaredFailure(_ object: [String: Any]) -> StreamResult {
    let error = object["error"] as? [String: Any]
    return StreamResult(
      isError: true,
      answer: error?["message"] as? String
        ?? object["message"] as? String
        ?? object["text"] as? String
        ?? "",
    )
  }
}
