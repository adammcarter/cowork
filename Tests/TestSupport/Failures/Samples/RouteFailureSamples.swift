import CoworkConfig
import CoworkFailures

/// Every case of RouteFailure, built with a detail.
public enum RouteFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case unknown, unavailable, malformed, providerRequired, providerNotFronted, modelRequired,
         invalidSelection, modelNotAllowed
  }

  public static func kind(of failure: RouteFailure) -> Kind {
    switch failure {
    case .unknown: .unknown
    case .unavailable: .unavailable
    case .malformed: .malformed
    case .providerRequired: .providerRequired
    case .providerNotFronted: .providerNotFronted
    case .modelRequired: .modelRequired
    case .invalidSelection: .invalidSelection
    case .modelNotAllowed: .modelNotAllowed
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> RouteFailure {
    switch kind {
    case .unknown: .unknown
    case .unavailable: .unavailable
    case .malformed: .malformed
    case .providerRequired: .providerRequired
    case .providerNotFronted: .providerNotFronted
    case .modelRequired: .modelRequired
    case .invalidSelection: .invalidSelection
    case .modelNotAllowed: .modelNotAllowed(row: "cli", model: detail, allowed: ["small"])
    }
  }
}
