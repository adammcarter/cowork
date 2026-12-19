import CoworkContract

/// Serializes validation and journal publication with ending decisions on the same record.
public protocol ConversationRecording: Sendable {
  func converse(_ id: DispatchID, _ command: ConversationCommand) async throws(ConversationFailure)
    -> ConversationJournal
}
