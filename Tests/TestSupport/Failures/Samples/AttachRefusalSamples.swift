import CoworkDaemon
import CoworkFailures

/// Every case of AttachRefusal, built with a detail.
public enum AttachRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case hungUpBeforeSayingWhoItWas, saidTooMuchBeforeItsFirstNewline, saidSomethingThatIsNotAHello
  }

  public static func kind(of failure: AttachRefusal) -> Kind {
    switch failure {
    case .hungUpBeforeSayingWhoItWas: .hungUpBeforeSayingWhoItWas
    case .saidTooMuchBeforeItsFirstNewline: .saidTooMuchBeforeItsFirstNewline
    case .saidSomethingThatIsNotAHello: .saidSomethingThatIsNotAHello
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> AttachRefusal {
    switch kind {
    case .hungUpBeforeSayingWhoItWas: .hungUpBeforeSayingWhoItWas
    case .saidTooMuchBeforeItsFirstNewline: .saidTooMuchBeforeItsFirstNewline
    case .saidSomethingThatIsNotAHello: .saidSomethingThatIsNotAHello
    }
  }
}
