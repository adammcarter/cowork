import CoworkDaemon
import CoworkFailures

/// Every case of ConfigurationFault, built with a detail.
public enum ConfigurationFaultSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case whole
  }

  public static func kind(of failure: ConfigurationFault) -> Kind {
    _ = failure
    return .whole
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> ConfigurationFault {
    switch kind {
    case .whole: ConfigurationFault(path: detail, reason: detail)
    }
  }
}
