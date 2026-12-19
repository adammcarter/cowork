import CoworkFailures
import CoworkFiles

/// Every case of FileAccessFailure, built with a detail.
public enum FileAccessFailureSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case whole
  }

  public static func kind(of failure: FileAccessFailure) -> Kind {
    _ = failure
    return .whole
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> FileAccessFailure {
    switch kind {
    case .whole: FileAccessFailure(path: "/Users/someone/.cowork/role", reason: detail)
    }
  }
}
