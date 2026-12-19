import CoworkFailures
import CoworkWorkers

/// Every case of ToolServerRefusal, built with a detail.
public enum ToolServerRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case notDeclared, namedTwice, rowTakesNoServers, fileNeedsAProvisionedWorkspace,
         protectedOverride, invalidOverride, unusableVariable
  }

  public static func kind(of failure: ToolServerRefusal) -> Kind {
    switch failure {
    case .notDeclared: .notDeclared
    case .namedTwice: .namedTwice
    case .rowTakesNoServers: .rowTakesNoServers
    case .fileNeedsAProvisionedWorkspace: .fileNeedsAProvisionedWorkspace
    case .protectedOverride: .protectedOverride
    case .invalidOverride: .invalidOverride
    case .unusableVariable: .unusableVariable
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> ToolServerRefusal {
    switch kind {
    case .notDeclared: .notDeclared(detail)
    case .namedTwice: .namedTwice(detail)
    case .rowTakesNoServers: .rowTakesNoServers
    case .fileNeedsAProvisionedWorkspace: .fileNeedsAProvisionedWorkspace(file: detail)
    case .protectedOverride: .protectedOverride(server: "files", variable: detail)
    case .invalidOverride: .invalidOverride(server: "files", variable: detail)
    case .unusableVariable: .unusableVariable(detail)
    }
  }
}
