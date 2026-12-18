import CoworkFailures
import CoworkRecords

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#settlement-fault-word
extension SettlementFault: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .ending: .fault("settlement.ending_unrecorded")
    case .output: .fault("settlement.output_unsealed")
    case .completion: .fault("settlement.completion_unrecorded")
    case .cleanup: .fault("settlement.cleanup_failed")
    case .persisted: .fault("settlement.faulted")
    }
  }

  public var subject: String? {
    switch self {
    case let .ending(inner), let .completion(inner): inner.subject
    case let .output(inner): inner.subject
    case .cleanup, .persisted: nil
    }
  }

  /// The inner failure's word and detail: this fault says which stage failed,
  /// and what failed there is detail.
  public var detail: String? {
    switch self {
    case let .ending(inner), let .completion(inner): Self.staged(inner)
    case let .output(inner): Self.staged(inner)
    case let .cleanup(text), let .persisted(text): text
    }
  }

  private static func staged(_ inner: some FailureNaming) -> String {
    [inner.word.text, inner.detail].compactMap(\.self).joined(separator: ": ")
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#settlement-fault-word
