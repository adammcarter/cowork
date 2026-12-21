/// What a tool refuses in its own arguments, named by the word it says.
///
/// Each case is a word a client branches on. The sentence after the word, which
/// says what to send instead, travels beside it in `ToolFailure`. A word another
/// failure type already says (an invalid dispatch id, a page limit, a cursor) is
/// not repeated here: the tool throws that type's case instead.
public enum ToolRefusal: Error, Equatable, Sendable {
  /// A workspace that is neither an absolute path nor provisioned or none.
  case workspaceUnsupported
  /// Standing prose that instructs nothing.
  case standingEmpty
  /// Standing prose over its byte ceiling.
  case standingTooLarge
  /// Arguments that are not a JSON object.
  case argumentsNotObject
  /// An argument the tool's schema does not declare.
  case argumentUndeclared
  /// A required argument left out.
  case argumentMissing
  /// An argument that must be a string and is not.
  case argumentNotString
  /// Text that is empty, holds a NUL or runs past its ceiling.
  case argumentNotBoundedText
  /// A counter that is not a positive exact integer.
  case argumentNotCounter
  /// A value outside the words the argument allows.
  case argumentNotChoice
  /// An argument that must be an array and is not.
  case argumentNotArray
  /// An array that must hold strings and holds something else.
  case argumentNotStrings
  /// A listing that does not say session or global.
  case scopeRequired
  /// A task filter outside 1 through 2048 UTF-8 bytes.
  case filterTaskSize
  /// A workspace filter over 4096 UTF-8 bytes.
  case filterWorkspaceTooLong
  /// A workspace filter naming `provisioned`, which no record stores.
  case filterWorkspaceNotStored
  /// A state filter that names no dispatch state.
  case filterStateUnknown
  /// A status detail that is not status_only, with_full_task, with_full_question
  /// or with_full_message.
  case detailUnknown
  // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#refusal-words
  /// A message or question number given without the detail that reads it.
  case detailNumberStray
  /// A with_full_message read that names no message.
  case detailNumberMissing
  /// A message number that names no message the worker sent.
  case messageUnknown
  /// A question number that names no question the worker asked.
  case questionUnknown
  // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#refusal-words
  /// A tool this set does not serve.
  case toolUnknown
  /// A backend model given as empty text.
  case backendModelEmpty
  /// A backend row given as empty text.
  case backendRowEmpty
  /// A start that names no workspace.
  case workspaceRequired
  /// An interactive flag that is not a boolean.
  case interactiveNotBoolean
  /// A workers choice that is neither attached nor detached.
  case workersUnknown
  /// A teardown that is not an object with a command.
  case teardownInvalid
  /// An acknowledgement of a changed backend missing the predecessor or a fingerprint.
  case acknowledgementIncomplete
  /// Tool servers not given as an array.
  case toolServersNotArray
  /// A tool server entry with an empty name.
  case toolServerNameEmpty
  /// A tool server entry that brings its own command or args.
  case toolServerCommandRefused
  /// A tool server environment that is not an object.
  case toolServerEnvNotObject
  /// A tool server environment holding a value that is not a string.
  case toolServerEnvNotStrings
  /// An output source that names no stream.
  case outputSourceInvalid
  /// An output view that is neither bytes nor text.
  case outputViewInvalid
  /// A read from the end that also carries a cursor.
  case outputEndWithCursor
  /// A byte limit outside 1 through 1048576.
  case outputMaxBytesInvalid
  /// An observed message count below zero.
  case showedNegativeCount
  /// A question the journal did not show as asked.
  case questionNotPublished
  /// A reply that answers both or neither of a turn and a question.
  case replyAmbiguous
  /// A finish report past the journal's text ceiling.
  case finishTooLarge
  /// A finish outcome that names no outcome.
  case finishOutcomeInvalid
  /// Deliverables not given as an array of at most 32 entries.
  case finishDeliverablesInvalid
  /// A deliverable that is not exactly a name and a detail.
  case finishDeliverableInvalid
}
