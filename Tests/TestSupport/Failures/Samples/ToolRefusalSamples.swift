import CoworkFailures
import CoworkToolKit

/// Every case of ToolRefusal, built with a detail.
///
/// Both switches are getters, as DaemonRefusal's samples are: a function with a
/// case per line counts every case against its complexity, and the switch has
/// to name every case for the compiler to hold the walk complete.
public enum ToolRefusalSamples: FailureSampling {
  public enum Kind: String, CaseIterable, Sendable {
    case workspaceUnsupported, standingEmpty, standingTooLarge, argumentsNotObject,
         argumentUndeclared, argumentMissing, argumentNotString, argumentNotBoundedText,
         argumentNotCounter, argumentNotChoice, argumentNotArray, argumentNotStrings,
         scopeRequired, filterTaskSize, filterWorkspaceTooLong, filterWorkspaceNotStored,
         filterStateUnknown, detailUnknown, detailNumberStray, detailNumberMissing,
         messageUnknown, questionUnknown, toolUnknown, backendModelEmpty, backendRowEmpty,
         workspaceRequired, interactiveNotBoolean, workersUnknown, teardownInvalid,
         acknowledgementIncomplete, toolServersNotArray, toolServerNameEmpty,
         toolServerCommandRefused, toolServerEnvNotObject, toolServerEnvNotStrings,
         outputSourceInvalid, outputViewInvalid, outputEndWithCursor, outputMaxBytesInvalid,
         showedNegativeCount, questionNotPublished, replyAmbiguous, finishTooLarge,
         finishOutcomeInvalid, finishDeliverablesInvalid, finishDeliverableInvalid
  }

  /// One case built; ToolRefusal carries no detail.
  struct Built {
    let kind: Kind

    var failure: ToolRefusal {
      switch kind {
      case .workspaceUnsupported: .workspaceUnsupported
      case .standingEmpty: .standingEmpty
      case .standingTooLarge: .standingTooLarge
      case .argumentsNotObject: .argumentsNotObject
      case .argumentUndeclared: .argumentUndeclared
      case .argumentMissing: .argumentMissing
      case .argumentNotString: .argumentNotString
      case .argumentNotBoundedText: .argumentNotBoundedText
      case .argumentNotCounter: .argumentNotCounter
      case .argumentNotChoice: .argumentNotChoice
      case .argumentNotArray: .argumentNotArray
      case .argumentNotStrings: .argumentNotStrings
      case .scopeRequired: .scopeRequired
      case .filterTaskSize: .filterTaskSize
      case .filterWorkspaceTooLong: .filterWorkspaceTooLong
      case .filterWorkspaceNotStored: .filterWorkspaceNotStored
      case .filterStateUnknown: .filterStateUnknown
      case .detailUnknown: .detailUnknown
      case .detailNumberStray: .detailNumberStray
      case .detailNumberMissing: .detailNumberMissing
      case .messageUnknown: .messageUnknown
      case .questionUnknown: .questionUnknown
      case .toolUnknown: .toolUnknown
      case .backendModelEmpty: .backendModelEmpty
      case .backendRowEmpty: .backendRowEmpty
      case .workspaceRequired: .workspaceRequired
      case .interactiveNotBoolean: .interactiveNotBoolean
      case .workersUnknown: .workersUnknown
      case .teardownInvalid: .teardownInvalid
      case .acknowledgementIncomplete: .acknowledgementIncomplete
      case .toolServersNotArray: .toolServersNotArray
      case .toolServerNameEmpty: .toolServerNameEmpty
      case .toolServerCommandRefused: .toolServerCommandRefused
      case .toolServerEnvNotObject: .toolServerEnvNotObject
      case .toolServerEnvNotStrings: .toolServerEnvNotStrings
      case .outputSourceInvalid: .outputSourceInvalid
      case .outputViewInvalid: .outputViewInvalid
      case .outputEndWithCursor: .outputEndWithCursor
      case .outputMaxBytesInvalid: .outputMaxBytesInvalid
      case .showedNegativeCount: .showedNegativeCount
      case .questionNotPublished: .questionNotPublished
      case .replyAmbiguous: .replyAmbiguous
      case .finishTooLarge: .finishTooLarge
      case .finishOutcomeInvalid: .finishOutcomeInvalid
      case .finishDeliverablesInvalid: .finishDeliverablesInvalid
      case .finishDeliverableInvalid: .finishDeliverableInvalid
      }
    }
  }

  public static func kind(of failure: ToolRefusal) -> Kind {
    failure.sampleKind
  }

  public static func sample(
    _ kind: Kind,
    detail _: String,
  ) -> ToolRefusal {
    Built(kind: kind).failure
  }
}

private extension ToolRefusal {
  var sampleKind: ToolRefusalSamples.Kind {
    switch self {
    case .workspaceUnsupported: .workspaceUnsupported
    case .standingEmpty: .standingEmpty
    case .standingTooLarge: .standingTooLarge
    case .argumentsNotObject: .argumentsNotObject
    case .argumentUndeclared: .argumentUndeclared
    case .argumentMissing: .argumentMissing
    case .argumentNotString: .argumentNotString
    case .argumentNotBoundedText: .argumentNotBoundedText
    case .argumentNotCounter: .argumentNotCounter
    case .argumentNotChoice: .argumentNotChoice
    case .argumentNotArray: .argumentNotArray
    case .argumentNotStrings: .argumentNotStrings
    case .scopeRequired: .scopeRequired
    case .filterTaskSize: .filterTaskSize
    case .filterWorkspaceTooLong: .filterWorkspaceTooLong
    case .filterWorkspaceNotStored: .filterWorkspaceNotStored
    case .filterStateUnknown: .filterStateUnknown
    case .detailUnknown: .detailUnknown
    case .detailNumberStray: .detailNumberStray
    case .detailNumberMissing: .detailNumberMissing
    case .messageUnknown: .messageUnknown
    case .questionUnknown: .questionUnknown
    case .toolUnknown: .toolUnknown
    case .backendModelEmpty: .backendModelEmpty
    case .backendRowEmpty: .backendRowEmpty
    case .workspaceRequired: .workspaceRequired
    case .interactiveNotBoolean: .interactiveNotBoolean
    case .workersUnknown: .workersUnknown
    case .teardownInvalid: .teardownInvalid
    case .acknowledgementIncomplete: .acknowledgementIncomplete
    case .toolServersNotArray: .toolServersNotArray
    case .toolServerNameEmpty: .toolServerNameEmpty
    case .toolServerCommandRefused: .toolServerCommandRefused
    case .toolServerEnvNotObject: .toolServerEnvNotObject
    case .toolServerEnvNotStrings: .toolServerEnvNotStrings
    case .outputSourceInvalid: .outputSourceInvalid
    case .outputViewInvalid: .outputViewInvalid
    case .outputEndWithCursor: .outputEndWithCursor
    case .outputMaxBytesInvalid: .outputMaxBytesInvalid
    case .showedNegativeCount: .showedNegativeCount
    case .questionNotPublished: .questionNotPublished
    case .replyAmbiguous: .replyAmbiguous
    case .finishTooLarge: .finishTooLarge
    case .finishOutcomeInvalid: .finishOutcomeInvalid
    case .finishDeliverablesInvalid: .finishDeliverablesInvalid
    case .finishDeliverableInvalid: .finishDeliverableInvalid
    }
  }
}
