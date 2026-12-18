import CoworkFailures
import CoworkTransport

/// Every case of WireFault, built with a detail.
public enum WireFaultSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case theFarEndHasGone, theWireHasBeenLetGo, theKernelRefused, outboundBudgetExceeded
  }

  public static func kind(of failure: WireFault) -> Kind {
    switch failure {
    case .theFarEndHasGone: .theFarEndHasGone
    case .theWireHasBeenLetGo: .theWireHasBeenLetGo
    case .theKernelRefused: .theKernelRefused
    case .outboundBudgetExceeded: .outboundBudgetExceeded
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> WireFault {
    switch kind {
    case .theFarEndHasGone: .theFarEndHasGone
    case .theWireHasBeenLetGo: .theWireHasBeenLetGo
    case .theKernelRefused: .theKernelRefused(detail)
    case .outboundBudgetExceeded: .outboundBudgetExceeded(bytes: 2, limit: 1)
    }
  }
}
