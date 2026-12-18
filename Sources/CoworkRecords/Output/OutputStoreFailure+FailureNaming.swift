import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#output-store-failure-word
extension OutputStoreFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .noSuchDispatch: .refused("dispatch.not_found")
    case .alreadySealed: .fault("output.already_sealed")
    case .notSealed: .fault("output.not_sealed")
    case .retentionRefused: .fault("output.retention_refused")
    case .unreadable: .fault("output.read_failed")
    case .unwritable: .fault("output.unwritable")
    }
  }

  public var subject: String? {
    switch self {
    case let .noSuchDispatch(id), let .alreadySealed(id), let .notSealed(id),
         let .retentionRefused(id, _), let .unreadable(id, _), let .unwritable(id, _):
      id.value
    }
  }

  public var detail: String? {
    switch self {
    case let .retentionRefused(_, reason), let .unreadable(_, reason), let .unwritable(_, reason):
      reason
    case .noSuchDispatch, .alreadySealed, .notSealed:
      nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#output-store-failure-word
