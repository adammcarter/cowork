import CoworkFailures
import CoworkWorkers

/// Every case of InteractiveRefusal, built with a detail.
public enum InteractiveRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case noDriver, unsupportedDriver, unknownDriver, conflictingDriver, resumeUnavailable,
         resumeOrToolServersUnsupported
  }

  public static func kind(of failure: InteractiveRefusal) -> Kind {
    switch failure {
    case .noDriver: .noDriver
    case .unsupportedDriver: .unsupportedDriver
    case .unknownDriver: .unknownDriver
    case .conflictingDriver: .conflictingDriver
    case .resumeUnavailable: .resumeUnavailable
    case .resumeOrToolServersUnsupported: .resumeOrToolServersUnsupported
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> InteractiveRefusal {
    switch kind {
    case .noDriver: .noDriver
    case .unsupportedDriver: .unsupportedDriver(detail)
    case .unknownDriver: .unknownDriver(detail)
    case .conflictingDriver: .conflictingDriver(detail)
    case .resumeUnavailable: .resumeUnavailable
    case .resumeOrToolServersUnsupported: .resumeOrToolServersUnsupported
    }
  }
}
