import CoworkFailures
import CoworkRecords

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#ledger-failure-word
extension LedgerFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .invalidID: .refused("dispatch.invalid_id")
    case .notFound: .refused("dispatch.not_found")
    case let .storage(inner): inner.word
    case .invalidLimit: .refused("list.invalid_limit")
    case .invalidOffset: .refused("list.invalid_offset")
    }
  }

  public var subject: String? {
    switch self {
    case let .notFound(id): id.value
    case let .storage(inner): inner.subject
    case .invalidID, .invalidLimit, .invalidOffset: nil
    }
  }

  public var detail: String? {
    guard case let .storage(inner) = self else { return nil }
    return inner.detail
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#ledger-failure-word
