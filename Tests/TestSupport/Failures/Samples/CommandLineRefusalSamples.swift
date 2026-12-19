import CoworkCLI
import CoworkFailures

/// Every case of CommandLineRefusal, built with a detail.
public enum CommandLineRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case pathInvalid
  }

  public static func kind(of failure: CommandLineRefusal) -> Kind {
    switch failure {
    case .pathInvalid: .pathInvalid
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> CommandLineRefusal {
    switch kind {
    case .pathInvalid: .pathInvalid
    }
  }
}
