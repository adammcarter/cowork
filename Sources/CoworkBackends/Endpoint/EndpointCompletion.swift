import CoworkConfig
import CoworkTransport
import Foundation

/// The one shape that may reach a verdict: one plain assistant text message,
/// the finish reason the provider actually emitted, and whatever usage the
/// same validated body carried.
///
/// Nothing else can reach the verdict, for the reason a verified declaration
/// exists: raw JSON must not arrive at an ending wearing a completion's
/// clothes. Usage rides here so it is read once, from a body that already
/// passed the dialect gate, and never scavenged from a refused one.
struct EndpointCompletion {
  /// What the dialect gate made of a body.
  enum Validation {
    case completion(EndpointCompletion)
    case violation(String)
  }

  let text: String
  /// Absent where the provider emitted none; this gate does not invent one.
  let finish: String?
  let usage: EndpointUsage

  /// The word this dialect spells a completed generation with.
  ///
  /// Switched rather than tested, and with no `default`: a wire format added
  /// later is a compile error here, at the one place that knows the answer,
  /// instead of silently inheriting a dialect nobody chose for it.
  static func stopWord(for kind: ProviderKind) -> String {
    switch kind {
    case .anthropic: "end_turn"
    case .openAICompatible: "stop"
    }
  }

  static func validated(_ bytes: Data, kind: ProviderKind) -> Validation {
    guard JSONNesting.isWithinBound(bytes),
          let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]
    else {
      return .violation("body_is_not_json")
    }
    guard !present(object["error"]) else { return .violation("provider_error_object") }
    return switch kind {
    case .anthropic: anthropic(object)
    case .openAICompatible: openAI(object)
    }
  }

  private static func openAI(_ object: [String: Any]) -> Validation {
    guard let choices = object["choices"] as? [Any] else { return .violation("no_choices") }
    // Zero is nothing to answer with, and two is cowork choosing which answer
    // counts — then reporting the winner as though the provider had chosen it.
    guard choices.count == 1 else { return .violation("choices=\(choices.count)") }
    guard let choice = choices[0] as? [String: Any] else {
      return .violation("choice_is_not_an_object")
    }
    guard let message = choice["message"] as? [String: Any] else {
      return .violation("choice_carries_no_message")
    }
    if let role = message["role"] as? String, role != "assistant" {
      return .violation("message_role_is_not_assistant")
    }
    if let violation = continuation(in: message) {
      return .violation(violation)
    }
    guard let text = message["content"] as? String else {
      return .violation("message_content_is_not_text")
    }
    return finished(text: text, reason: choice["finish_reason"] as? String, object: object)
  }

  private static func anthropic(_ object: [String: Any]) -> Validation {
    // A `tool_use` block is a continuation as much as `tool_calls` is, and it
    // fails here on the same rule: every block must be plain text.
    guard let content = object["content"] as? [[String: Any]], !content.isEmpty,
          content.allSatisfy({ $0["type"] as? String == "text" && $0["text"] is String })
    else { return .violation("content_is_not_one_text_block") }
    return finished(
      text: content.compactMap { $0["text"] as? String }.joined(separator: "\n"),
      reason: object["stop_reason"] as? String,
      object: object,
    )
  }

  /// The SHAPE disqualifies a continuation, never the finish reason: a message
  /// carrying `tool_calls` arrives labelled `finish_reason: "stop"`, and it is
  /// a continuation this build has neither the authority nor the state to
  /// execute. The legacy spelling is the same trap under an older key.
  ///
  /// Present AND not null. A provider writing `"tool_calls": null` for a plain
  /// answer is saying there are none, and refusing that would be cowork
  /// reading JSON's own word for absence as a continuation.
  private static func continuation(in message: [String: Any]) -> String? {
    if present(message["tool_calls"]) {
      return "message_carries_tool_calls"
    }
    if present(message["function_call"]) {
      return "message_carries_a_function_call"
    }
    return nil
  }

  private static func finished(
    text: String,
    reason: String?,
    object: [String: Any],
  ) -> Validation {
    // An empty reason is not a reason. Filling it in — as `stop`, or as
    // anything — would invent the one fact the whole verdict rests on.
    if let reason, reason.isEmpty {
      return .violation("finish_reason_is_empty")
    }
    return .completion(EndpointCompletion(
      text: text,
      finish: reason,
      // Usage attaches to every validated completion, `length` included:
      // the verdict and the counts are independent facts.
      usage: EndpointUsage.read(object),
    ))
  }

  /// Whether a JSON member is there at all. `NSNull` is the document saying
  /// the field is absent, and reading it as a value would refuse answers no
  /// provider meant to qualify.
  private static func present(_ member: Any?) -> Bool {
    guard let member else { return false }
    return !(member is NSNull)
  }
}
