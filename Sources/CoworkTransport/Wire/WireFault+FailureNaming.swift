import CoworkFailures

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#wire-fault-word
extension WireFault: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .theFarEndHasGone, .theWireHasBeenLetGo, .theKernelRefused: .fault("daemon.unreachable")
    case .outboundBudgetExceeded: .fault("wire.budget_exceeded")
    }
  }

  public var detail: String? {
    description
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#wire-fault-word
