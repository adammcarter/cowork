import CoworkConfig

/// Discovery and admission consult the same loaded driver predicate.
public func sessionWarnings(_ row: any CLIDescribing) -> [String] {
  guard row.session != nil else { return [] }
  do { try SessionSelection.validate(row)
    return []
  } catch {
    if case let .invalidChoice(reason) = error {
      return [reason]
    }
    return ["\(error)"]
  }
}
