import CoworkFailures
import CoworkRecords

// @use-case:tools.rendering.no-failure-detail-reaches-the-client#daemon-refusal-word
/// The words the daemon says that no other failure owns: until now each was
/// a string literal at the place it was sent. The words do not change.
public enum DaemonRefusal: FailureNaming, Equatable {
  /// No live dispatch this session owns.
  case cancelNotOwned
  /// No live worker for this task.
  case cancelNotLive
  /// A task id that is not a task id.
  case taskMalformedID
  /// The task's note names no dispatch.
  case taskNoSuchDispatch
  /// No note for this task.
  case taskUnknown
  /// The task's note could not be read; the system's words.
  case taskUnreadable(String)
  /// A launch was refused and said nothing more.
  case launchRefused
  /// A cursor that is expired, foreign, malformed or for another query; what
  /// was wrong with it.
  case cursorInvalid(String)
  /// The answer would not fit the wire.
  case answerTooLarge
  /// The backends listing could not be read.
  case backendUnavailable
  /// The project the session chose is not one it may choose.
  case invalidSelection
  /// A request the daemon could not read as the ask it was sent as; which.
  case requestMalformed(String)
  /// The daemon is stopping and takes nothing new.
  case stopping
  /// The daemon is retiring, and why.
  case retiring(String)
  /// Another session already holds this dispatch.
  case alreadyHeld(DispatchID)
  /// Asked to retire if alone, with another session still attached.
  case retireInUse

  public var word: FailureWord {
    switch self {
    case .cancelNotOwned: .refused("cancel.not_owned")
    case .cancelNotLive: .refused("cancel.not_live")
    case .taskMalformedID: .refused("task.malformed_id")
    case .taskNoSuchDispatch: .refused("task.no_such_dispatch")
    case .taskUnknown: .refused("task.unknown")
    case .taskUnreadable: .fault("task.unreadable")
    case .launchRefused: .refused("launch.refused")
    case .cursorInvalid: .refused("cursor.invalid")
    case .answerTooLarge: .fault("answer.too_large")
    case .backendUnavailable: .refused("backend.unavailable")
    case .invalidSelection: .refused("project.invalid_selection")
    case .requestMalformed: .refused("request.malformed")
    case .stopping: .fault("daemon.stopping")
    case .retiring: .fault("daemon.retiring")
    case .alreadyHeld: .refused("dispatch.already_held")
    case .retireInUse: .refused("retire.in_use")
    }
  }

  public var subject: String? {
    guard case let .alreadyHeld(id) = self else { return nil }
    return id.value
  }

  public var detail: String? {
    switch self {
    case let .taskUnreadable(text), let .cursorInvalid(text), let .requestMalformed(text),
         let .retiring(text):
      text
    default:
      nil
    }
  }
}

// @use-case:end tools.rendering.no-failure-detail-reaches-the-client#daemon-refusal-word
