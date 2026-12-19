public extension Record {
  /// Invoked inside the store's ending transaction so declarations cannot race settlement.
  ///
  /// A declared_result row has its state weighed against the declaration. On
  /// every row, a worker that called finish answers with its declared summary:
  /// what the output rule extracted is the answer only when it never did.
  func declaredEnding(_ proposed: Ending) -> Ending {
    guard let declaredOutcome else { return proposed }
    // @use-case:workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#answer
    let judged = verdictRule == "declared_result" ? declaredOutcome.weighing(proposed) : proposed
    return judged.answering(declaredOutcome.summary)
    // @use-case:end workers.outcomes.a-worker-that-called-finish-answers-with-its-summary#answer
  }
}
