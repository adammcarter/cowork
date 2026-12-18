import CoworkFailures
import CoworkWorkers

/// Every case of ChoiceRefusal, built with a detail.
public enum ChoiceRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case route, isolation, home, interactive, teardown, request, plan, session, provider
  }

  public static func kind(of failure: ChoiceRefusal) -> Kind {
    switch failure {
    case .route: .route
    case .isolation: .isolation
    case .home: .home
    case .interactive: .interactive
    case .teardown: .teardown
    case .request: .request
    case .plan: .plan
    case .session: .session
    case .provider: .provider
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> ChoiceRefusal {
    switch kind {
    case .route: .route(.modelNotAllowed(row: detail, model: detail, allowed: [detail]))
    case .isolation: .isolation(.prepareFailed(detail))
    case .home: .home(.homeUntrusted)
    case .interactive: .interactive(.unknownDriver(detail))
    case .teardown: .teardown(.endingUnknown(detail))
    case .request: .request(.bypassNotRequested)
    case .plan: .plan(.executableNotAbsolute(detail))
    case .session: .session(.journalUnavailable)
    case .provider: .provider(.workspaceRefused)
    }
  }
}
