import CoworkFailures
import CoworkWorkers

/// Every case of InvocationRefusal, built with a detail.
public enum InvocationRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case rowTakesNoModel, rowTakesNoStanding, standingFileNotATemplate, standingCarrierUnavailable,
         rowTakesNoEffort, rowCannotResume, emptyTask
  }

  public static func kind(of failure: InvocationRefusal) -> Kind {
    switch failure {
    case .rowTakesNoModel: .rowTakesNoModel
    case .rowTakesNoStanding: .rowTakesNoStanding
    case .standingFileNotATemplate: .standingFileNotATemplate
    case .standingCarrierUnavailable: .standingCarrierUnavailable
    case .rowTakesNoEffort: .rowTakesNoEffort
    case .rowCannotResume: .rowCannotResume
    case .emptyTask: .emptyTask
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> InvocationRefusal {
    switch kind {
    case .rowTakesNoModel: .rowTakesNoModel
    case .rowTakesNoStanding: .rowTakesNoStanding
    case .standingFileNotATemplate: .standingFileNotATemplate
    case .standingCarrierUnavailable: .standingCarrierUnavailable
    case .rowTakesNoEffort: .rowTakesNoEffort
    case .rowCannotResume: .rowCannotResume
    case .emptyTask: .emptyTask
    }
  }
}
