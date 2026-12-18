import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#invocation-refusal-word
extension InvocationRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .rowTakesNoModel: .refused("invocation.row_takes_no_model")
    case .rowTakesNoStanding: .refused("invocation.row_takes_no_standing")
    case .standingFileNotATemplate: .refused("invocation.standing_file_not_a_template")
    case .standingCarrierUnavailable: .refused("invocation.standing_carrier_unavailable")
    case .rowTakesNoEffort: .refused("invocation.row_takes_no_effort")
    case .rowCannotResume: .refused("invocation.row_cannot_resume")
    case .emptyTask: .refused("invocation.empty_task")
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#invocation-refusal-word
