import CoworkContract

/// Where task notes live. One adopter writes files beside the records; a test's
/// adopter keeps them in memory.
public protocol TaskNoteStoring: Sendable {
  /// Writes a note that does not yet exist. Refuses one that does.
  func create(_ note: TaskNote) async throws(TaskNoteFailure)
  /// The note by task id, or nil only when absent.
  func read(_ task: TaskID) async throws(TaskNoteFailure) -> TaskNote?
  /// Ends a task once, in one step of the store's own, so two endings racing
  /// leave exactly one: see `TaskNote.settled(as:)`.
  func settle(_ task: TaskID, as progress: TaskProgress) async throws(TaskNoteFailure)
    -> TaskNote
}

public extension TaskNoteStoring {
  /// Notes a task. Noting the same task for the same dispatch and watch again
  /// answers the note already kept; naming anything else for it is refused.
  func note(_ note: TaskNote) async throws(TaskNoteFailure) -> TaskNote {
    do {
      try await create(note)
      return note
    } catch let .alreadyNoted(kept) {
      guard kept.dispatch == note.dispatch, kept.watch == note.watch else {
        throw .alreadyNoted(kept)
      }
      return kept
    }
  }
}
