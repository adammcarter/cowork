public extension Record {
  /// Invoked inside the store's ending transaction so declarations cannot race settlement.
  func declaredEnding(_ proposed: Ending) -> Ending {
    guard verdictRule == "declared_result", let declaredOutcome else { return proposed }
    return declaredOutcome.weighing(proposed)
  }
}
