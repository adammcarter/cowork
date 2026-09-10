/// One thing the worker said to its parent.
///
/// Records written before denials existed hold a bare string per message, so a
/// string decodes as a note. Everything written since is an object, and a
/// denial carries the two facts a reader acts on: which tool, and the reason
/// the stream gave for refusing it.
public struct ConversationMessage: Codable, Equatable, Sendable {
  public var kind: ConversationMessageKind
  public var text: String
  public var tool: String?
  public var reason: String?

  public init(
    kind: ConversationMessageKind = .note,
    text: String,
    tool: String? = nil,
    reason: String? = nil,
  ) {
    self.kind = kind
    self.text = text
    self.tool = tool
    self.reason = reason
  }

  /// The one line a text-only reader sees, so a monitor or a log never has to
  /// compose one of its own and disagree with the next reader that does.
  public static func denial(tool: String, reason: String) -> ConversationMessage {
    ConversationMessage(
      kind: .denied,
      text: "denied: " + tool + (reason.isEmpty ? "" : " — " + reason),
      tool: tool,
      reason: reason,
    )
  }

  private enum CodingKeys: String, CodingKey {
    case kind, text, tool, reason
  }

  public init(from decoder: any Decoder) throws {
    if let text = try? decoder.singleValueContainer().decode(String.self) {
      self.init(text: text)
      return
    }
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      kind: container.decodeIfPresent(ConversationMessageKind.self, forKey: .kind) ?? .note,
      text: container.decode(String.self, forKey: .text),
      tool: container.decodeIfPresent(String.self, forKey: .tool),
      reason: container.decodeIfPresent(String.self, forKey: .reason),
    )
  }
}
