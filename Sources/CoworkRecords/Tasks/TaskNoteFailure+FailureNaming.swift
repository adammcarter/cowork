import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#task-note-failure-word
extension TaskNoteFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .alreadyNoted: .refused("task.already_noted")
    case .unknown: .refused("task.unknown")
    case .alreadyEnded: .refused("task.already_ended")
    case .notAnEnding: .refused("task.not_an_ending")
    case .unwritable: .fault("task.unwritable")
    case .unreadable: .fault("task.unreadable")
    }
  }

  public var subject: String? {
    switch self {
    case let .alreadyNoted(note), let .alreadyEnded(note): note.task.value
    case let .unknown(task), let .notAnEnding(task), let .unwritable(task, _),
         let .unreadable(task, _):
      task.value
    }
  }

  public var detail: String? {
    switch self {
    case let .alreadyNoted(note), let .alreadyEnded(note): "noted for \(note.dispatch.value)"
    case let .unwritable(_, reason), let .unreadable(_, reason): reason
    case .unknown, .notAnEnding: nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#task-note-failure-word
