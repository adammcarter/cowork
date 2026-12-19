import CoworkConfig
import CoworkContract
import CoworkFailures

/// Discovery and admission consult the same loaded driver predicate.
public func sessionWarnings(_ row: any CLIDescribing) -> [SessionWarning] {
  guard row.session != nil else { return [] }
  do { try SessionSelection.validate(row)
    return []
  } catch {
    // The driver a row names is the owner's own configuration, so its name
    // rides beside the word, in a field of its own.
    // @use-case:tools.rendering.no-failure-detail-reaches-the-client#session-warning-worded
    // @use-case:backends.surface2.capability-warnings#driver-beside-the-word
    let driver: String? = if case let .choice(.interactive(refusal)) = error {
      refusal.driver
    } else {
      nil
    }
    return [SessionWarning(word: error.word, driver: driver)]
    // @use-case:end backends.surface2.capability-warnings#driver-beside-the-word
    // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#session-warning-worded
  }
}
