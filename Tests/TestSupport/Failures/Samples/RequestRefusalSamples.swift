import CoworkConfig
import CoworkContract
import CoworkFailures
import CoworkWorkers

/// Every case of RequestRefusal, built with a detail.
public enum RequestRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case tagTooLong, blankTag, duplicateTag, detachedConversation, bypassNotRequested,
         bypassNotDeclared
  }

  public static func kind(of failure: RequestRefusal) -> Kind {
    switch failure {
    case .tagTooLong: .tagTooLong
    case .blankTag: .blankTag
    case .duplicateTag: .duplicateTag
    case .detachedConversation: .detachedConversation
    case .bypassNotRequested: .bypassNotRequested
    case .bypassNotDeclared: .bypassNotDeclared
    }
  }

  public static func sample(
    _ kind: Kind,
    detail: String,
  ) -> RequestRefusal {
    switch kind {
    case .tagTooLong: .tagTooLong
    case .blankTag: .blankTag
    case .duplicateTag: .duplicateTag
    case .detachedConversation: .detachedConversation
    case .bypassNotRequested: .bypassNotRequested
    case .bypassNotDeclared: .bypassNotDeclared(.auto)
    }
  }
}
