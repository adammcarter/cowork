import CoworkFailures
import CoworkWorkers

/// Every case of SessionStartRefusal, built with a detail.
public enum SessionStartRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case journalDirectoryUnavailable, journalUnavailable, acpInitialization
  }

  public static func kind(of failure: SessionStartRefusal) -> Kind {
    switch failure {
    case .journalDirectoryUnavailable: .journalDirectoryUnavailable
    case .journalUnavailable: .journalUnavailable
    case .acpInitialization: .acpInitialization
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> SessionStartRefusal {
    switch kind {
    case .journalDirectoryUnavailable: .journalDirectoryUnavailable
    case .journalUnavailable: .journalUnavailable
    case .acpInitialization: .acpInitialization
    }
  }
}
