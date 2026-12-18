import Foundation

/// Step streams write no terminal result: the run ends at EOF, or on a declared error.
/// The answer is the text of the message whose step finished last: its text frames in
/// stream order, one per line, as the worker's own plain output shows them, with empty
/// frames adding no line. A frame may land after its step finished. A step that finished for tool calls, a step still
/// open, a declared error or an unreadable frame inside the final step leaves no answer.
struct StreamStepTurn: Sendable {
  private var texts: [String: [String]] = [:]
  private var starts: [String: Int] = [:]
  private var open: Set<String> = []
  private var last: (message: String, reason: String?)?
  private var failed = false
  private var frames = 0
  private var lastGap = 0

  // @use-case:workers.parity.a-step-stream-answers-with-its-final-step-text#final-step-text
  var answer: String? {
    guard !failed, open.isEmpty, let last, last.reason != "tool-calls",
          let frames = texts[last.message],
          lastGap < starts[last.message, default: 0] else { return nil }
    return frames.filter { !$0.isEmpty }.joined(separator: "\n")
  }

  mutating func consume(_ object: [String: Any]) {
    frames += 1
    let part = object["part"] as? [String: Any]
    let message = part?["messageID"] as? String
    switch object["type"] as? String {
    case "step_start":
      guard let message else { return }
      if starts[message] == nil {
        starts[message] = frames
      }
      open.insert(message)
    case "text":
      guard let message, part?["type"] as? String == "text",
            let text = part?["text"] as? String else { return }
      texts[message, default: []].append(text)
    case "step_finish":
      guard let message else { return }
      open.remove(message)
      let reason = part?["reason"] as? String
      last = (message, reason)
      if reason == "tool-calls" {
        texts[message] = nil
      }
    case "error":
      failed = true
    default:
      return
    }
  }

  /// A frame that could not be read may have held answer text.
  mutating func skip() {
    frames += 1
    lastGap = frames
  }

  // @use-case:end workers.parity.a-step-stream-answers-with-its-final-step-text#final-step-text
}
