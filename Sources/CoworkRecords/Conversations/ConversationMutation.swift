import CoworkContract

/// Applies exactly one journal operation to an unended record.
public enum ConversationMutation {
  public static func apply(_ command: ConversationCommand, to record: inout Record)
    throws(ConversationFailure) -> ConversationJournal
  {
    try command.validate()
    if let ending = record.ending {
      throw .ended(ending.state)
    }
    if case let .declare(report) = command {
      if let held = record.declaredOutcome, held != report {
        throw .declarationConflict
      }
      record.declaredOutcome = report
    }
    var journal = record.conversation ?? ConversationJournal()
    try journal.apply(command)
    record.conversation = journal
    return journal
  }
}
