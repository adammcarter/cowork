import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#route-failure-word
extension RouteFailure: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .unknown: .refused("backend.unknown")
    case .unavailable: .refused("backend.unavailable")
    case .malformed: .refused("backend.malformed")
    case .providerRequired: .refused("backend.provider_required")
    case .providerNotFronted: .refused("backend.provider_not_fronted")
    case .modelRequired: .refused("backend.model_required")
    case .invalidSelection: .refused("project.invalid_selection")
    case .modelNotAllowed: .refused("backend.model_not_allowed")
    }
  }

  public var detail: String? {
    guard case let .modelNotAllowed(row, model, allowed) = self else { return nil }
    return "row \(row), model \(model ?? "(none)"), allowed \(allowed.joined(separator: ", "))"
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#route-failure-word
