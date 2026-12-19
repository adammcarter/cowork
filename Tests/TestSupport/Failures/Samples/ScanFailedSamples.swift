import CoworkFailures
import CoworkWorkers

/// Every case of SystemProcessDiscovery.ScanFailed, built with a detail.
public enum ScanFailedSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case whole
  }

  public static func kind(of failure: SystemProcessDiscovery.ScanFailed) -> Kind {
    _ = failure
    return .whole
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> SystemProcessDiscovery.ScanFailed {
    switch kind {
    case .whole: SystemProcessDiscovery.ScanFailed(code: 1)
    }
  }
}
