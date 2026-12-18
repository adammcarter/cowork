/// One permission or approval a worker's own stream said it was refused.
///
/// `tool` is what the stream named — a tool name for a claude run, the command
/// or item for a codex one. `reason` is the words the stream gave, empty when
/// it gave none rather than filled in with a guess.
package struct StreamDenial: Sendable, Equatable {
  package let tool: String
  package let reason: String
  /// The stream's own correlation id, when it has one, so the same denial named
  /// twice — once live, once in the closing summary — is recorded once.
  package let key: String

  package init(tool: String, reason: String, key: String? = nil) {
    self.tool = tool
    self.reason = reason
    self.key = key ?? (tool + "\u{0}" + reason)
  }
}
