import CoworkConfig
import CoworkContract
import CoworkFailures

/// A launch refused for what was chosen: the backend, the row's shape, the
/// request's asks or what the host could ready for them. Each family keeps
/// its own fixed words, so a refusal reads the same on every tool and in the
/// stored record.
public enum ChoiceRefusal: Error, Equatable, Sendable {
  case route(RouteFailure)
  case isolation(IsolationRefusal)
  case home(IsolatedHomeRefusal)
  case interactive(InteractiveRefusal)
  case teardown(TeardownRefusal)
  case request(RequestRefusal)
  case plan(PlanRefusal)
  case session(SessionStartRefusal)
  case provider(ProviderRefusal)
}

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#choice-refusal-word
extension ChoiceRefusal: FailureNaming {
  public var word: FailureWord {
    inner.word
  }

  public var subject: String? {
    inner.subject
  }

  public var detail: String? {
    inner.detail
  }

  private var inner: any FailureNaming {
    switch self {
    case let .route(inner): inner
    case let .isolation(inner): inner
    case let .home(inner): inner
    case let .interactive(inner): inner
    case let .teardown(inner): inner
    case let .request(inner): inner
    case let .plan(inner): inner
    case let .session(inner): inner
    case let .provider(inner): inner
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#choice-refusal-word
