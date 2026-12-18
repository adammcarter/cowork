import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#role-failure-word
extension RoleFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .notOwned: .refused("role.not-owned")
    case .malformed: .fault("role.malformed")
    case .invalidSlot: .refused("role.invalid_slot")
    case .invalidTemplate: .fault("role.invalid_template")
    case .unreadable: .fault("role.unreadable")
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#role-failure-word
