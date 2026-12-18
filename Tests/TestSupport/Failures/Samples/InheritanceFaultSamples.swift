import CoworkDaemon
import CoworkFailures

/// Every case of InheritanceFault, built with a detail.
public enum InheritanceFaultSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case whole
  }

  public static func kind(of failure: InheritanceFault) -> Kind {
    _ = failure
    return .whole
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> InheritanceFault {
    switch kind {
    case .whole: InheritanceFault(UnwordedFailureSamples.Wordless(said: detail))
    }
  }
}
