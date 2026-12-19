import CoworkContract
import CoworkRecords

/// `TaskNoteStoring` in memory: the same refusals as the file store.
public actor MemoryTaskNoteStore: TaskNoteStoring {
  private var notes: [TaskID: TaskNote] = [:]

  public init(_ notes: [TaskNote] = []) {
    for note in notes {
      self.notes[note.task] = note
    }
  }

  public func create(_ note: TaskNote) throws(TaskNoteFailure) {
    if let kept = notes[note.task] {
      throw .alreadyNoted(kept)
    }
    notes[note.task] = note
  }

  public func read(_ task: TaskID) -> TaskNote? {
    notes[task]
  }

  public func settle(
    _ task: TaskID,
    as progress: TaskProgress,
  ) throws(TaskNoteFailure) -> TaskNote {
    guard let kept = notes[task] else { throw .unknown(task) }
    let settled = try kept.settled(as: progress)
    notes[task] = settled
    return settled
  }
}
