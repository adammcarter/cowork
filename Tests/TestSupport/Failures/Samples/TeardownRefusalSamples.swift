import CoworkContract
import CoworkFailures
import CoworkWorkers

/// Every case of TeardownRefusal, built with a detail.
public enum TeardownRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case needsProvisionedWorkspace, commandEmpty, executableNotAbsolute, unrepresentableArgument,
         argumentEntanglesWorkspace, endingNotTerminal, endingUnknown, endingDuplicated,
         endingsMustIncludeSucceeded
  }

  public static func kind(of failure: TeardownRefusal) -> Kind {
    switch failure {
    case .needsProvisionedWorkspace: .needsProvisionedWorkspace
    case .commandEmpty: .commandEmpty
    case .executableNotAbsolute: .executableNotAbsolute
    case .unrepresentableArgument: .unrepresentableArgument
    case .argumentEntanglesWorkspace: .argumentEntanglesWorkspace
    case .endingNotTerminal: .endingNotTerminal
    case .endingUnknown: .endingUnknown
    case .endingDuplicated: .endingDuplicated
    case .endingsMustIncludeSucceeded: .endingsMustIncludeSucceeded
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> TeardownRefusal {
    switch kind {
    case .needsProvisionedWorkspace: .needsProvisionedWorkspace
    case .commandEmpty: .commandEmpty
    case .executableNotAbsolute: .executableNotAbsolute
    case .unrepresentableArgument: .unrepresentableArgument
    case .argumentEntanglesWorkspace: .argumentEntanglesWorkspace
    case .endingNotTerminal: .endingNotTerminal(detail)
    case .endingUnknown: .endingUnknown(detail)
    case .endingDuplicated: .endingDuplicated(detail)
    case .endingsMustIncludeSucceeded: .endingsMustIncludeSucceeded
    }
  }
}
