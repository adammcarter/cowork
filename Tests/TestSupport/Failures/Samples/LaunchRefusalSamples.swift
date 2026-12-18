import CoworkFailures
import CoworkWorkers

/// Every case of LaunchRefusal, built with a detail.
public enum LaunchRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case invocation, environment, toolServers, spawn, unwritable, noSuchRow, invalidChoice,
         executableReplaced
  }

  public static func kind(of failure: LaunchRefusal) -> Kind {
    switch failure {
    case .invocation: .invocation
    case .environment: .environment
    case .toolServers: .toolServers
    case .spawn: .spawn
    case .unwritable: .unwritable
    case .noSuchRow: .noSuchRow
    case .invalidChoice: .invalidChoice
    case .executableReplaced: .executableReplaced
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> LaunchRefusal {
    switch kind {
    case .invocation: .invocation(.emptyTask)
    case .environment: .environment(.invalidVariable(variable: detail))
    case .toolServers: .toolServers(.notDeclared(detail))
    case .spawn: .spawn(.failed(detail))
    case .unwritable: .unwritable(path: detail, reason: detail)
    case .noSuchRow: .noSuchRow(detail)
    case .invalidChoice: .invalidChoice(detail)
    case .executableReplaced: .executableReplaced(detail)
    }
  }
}
