import CoworkFailures
import CoworkToolKit

/// Every case of ToolRefusal, built with a detail.
public enum ToolRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case workspaceUnsupported, standingEmpty, standingTooLarge, invalidID, cursorInvalid
  }

  public static func kind(of failure: ToolRefusal) -> Kind {
    switch failure {
    case .workspaceUnsupported: .workspaceUnsupported
    case .standingEmpty: .standingEmpty
    case .standingTooLarge: .standingTooLarge
    case .invalidID: .invalidID
    case .cursorInvalid: .cursorInvalid
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> ToolRefusal {
    switch kind {
    case .workspaceUnsupported: .workspaceUnsupported
    case .standingEmpty: .standingEmpty
    case .standingTooLarge: .standingTooLarge
    case .invalidID: .invalidID
    case .cursorInvalid: .cursorInvalid
    }
  }
}
