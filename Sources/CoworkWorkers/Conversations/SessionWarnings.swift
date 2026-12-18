import CoworkConfig
import CoworkFailures

/// Discovery and admission consult the same loaded driver predicate.
public func sessionWarnings(_ row: any CLIDescribing) -> [String] {
  guard row.session != nil else { return [] }
  do { try SessionSelection.validate(row)
    return []
  } catch {
    if case let .invalidChoice(reason) = error {
      return [reason]
    }
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#session-warning-worded
    return [error.word.text]
    // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#session-warning-worded
  }
}
