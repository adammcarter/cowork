import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#record-store-failure-word
extension RecordStoreFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .alreadyExists: .fault("record.already_exists")
    case .notFound: .refused("dispatch.not_found")
    case .alreadyEnded: .refused("record.already_ended")
    case .alreadyCompleted: .refused("record.already_completed")
    case .stillRunning: .refused("record.still_running")
    case .uncompleted: .refused("uncompleted")
    case .custodyHeld: .refused("record.custody_held")
    case .unreadable: .fault("unreadable")
    case .unwritable: .fault("unwritable")
    }
  }

  public var subject: String? {
    switch self {
    case let .alreadyExists(id), let .notFound(id), let .alreadyEnded(id),
         let .alreadyCompleted(id), let .stillRunning(id), let .uncompleted(id),
         let .custodyHeld(id):
      id.value
    case let .unreadable(id, _), let .unwritable(id, _):
      id?.value
    }
  }

  public var detail: String? {
    switch self {
    case let .unreadable(_, reason), let .unwritable(_, reason): reason
    default: nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#record-store-failure-word
