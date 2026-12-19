import CoworkConfig
import CoworkContract
import CoworkFailures

/// Why what a dispatch asked for cannot be given as asked.
public enum RequestRefusal: Error, Equatable, Sendable {
  case tagTooLong
  case blankTag
  case duplicateTag
  case detachedConversation
  case bypassNotRequested
  case bypassNotDeclared(ApprovalPosture)
}

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#request-refusal-word
extension RequestRefusal: FailureNaming {
  public var word: FailureWord {
    switch self {
    case .tagTooLong: .refused("tag.too_long")
    case .blankTag: .refused("tag.blank")
    case .duplicateTag: .refused("tag.duplicate")
    case .detachedConversation: .refused("request.detached_conversation")
    case .bypassNotRequested: .refused("approval.bypass_not_requested")
    case .bypassNotDeclared: .refused("approval.bypass_not_declared")
    }
  }

  public var detail: String? {
    switch self {
    case let .bypassNotDeclared(declared): "row declares \(declared.rawValue)"
    default: nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#request-refusal-word
