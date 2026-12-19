import CoworkContract
import CoworkFailures
import CoworkWorkers

/// Every case of SettlementFault, built with a detail.
public enum SettlementFaultSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case ending, output, completion, cleanup, persisted
  }

  public static func kind(of failure: SettlementFault) -> Kind {
    switch failure {
    case .ending: .ending
    case .output: .output
    case .completion: .completion
    case .cleanup: .cleanup
    case .persisted: .persisted
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> SettlementFault {
    let id = SampleSubjects.dispatch
    return switch kind {
    case .ending: .ending(.unreadable(id, detail))
    case .output: .output(.unwritable(id, detail))
    case .completion: .completion(.unwritable(id, detail))
    case .cleanup: .cleanup(detail)
    case .persisted: .persisted(detail)
    }
  }
}
