import CoworkFailures
import CoworkTransport

/// Every case of DetachRefusal, built with a detail.
public enum DetachRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case couldNotTakeSession, couldNotSayWhoIsServing
  }

  public static func kind(of failure: DetachRefusal) -> Kind {
    switch failure {
    case .couldNotTakeSession: .couldNotTakeSession
    case .couldNotSayWhoIsServing: .couldNotSayWhoIsServing
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> DetachRefusal {
    switch kind {
    case .couldNotTakeSession: .couldNotTakeSession(reason: detail)
    case .couldNotSayWhoIsServing: .couldNotSayWhoIsServing(path: detail, reason: detail)
    }
  }
}
