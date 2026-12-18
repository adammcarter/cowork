import CoworkConfig
import CoworkFailures

/// Discovery and admission consult the same loaded driver predicate.
public func sessionWarnings(_ row: any CLIDescribing) -> [String] {
  guard row.session != nil else { return [] }
  do { try SessionSelection.validate(row)
    return []
  } catch {
    // The driver a row names is the owner's own configuration, so its name
    // rides beside the word.
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#session-warning-worded
    return [error.settlementReason]
    // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#session-warning-worded
  }
}
