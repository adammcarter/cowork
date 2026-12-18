import CoworkFailures
import CoworkRecords

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#ledger-failure-word
extension LedgerFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .invalidID: .refused("invalidID")
    case .notFound: .refused("notFound")
    case let .storage(inner): inner.word
    case .invalidLimit: .refused("invalidLimit")
    case .invalidOffset: .refused("invalidOffset")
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
