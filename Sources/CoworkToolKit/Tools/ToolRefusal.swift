/// What a tool refuses in its own arguments, named by the word it says.
///
/// Each case is a word a client branches on. The sentence after the word, which
/// says what to send instead, travels beside it in `ToolFailure`.
public enum ToolRefusal: Error, Equatable, Sendable {
  /// A workspace that is neither an absolute path nor provisioned or none.
  case workspaceUnsupported
  /// Standing prose that instructs nothing.
  case standingEmpty
  /// Standing prose over its byte ceiling.
  case standingTooLarge
  /// An id that is not a dispatch id.
  case invalidID
  /// A cursor this session never issued, or one for another query.
  case cursorInvalid
}
