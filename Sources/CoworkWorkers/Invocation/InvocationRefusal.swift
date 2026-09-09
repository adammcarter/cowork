/// Why a request cannot be built into an invocation against a row. Every case is the caller's
/// to fix, and says which choice the row does not take.
public enum InvocationRefusal: Error, Equatable, Sendable {
  /// The dispatch named a model and the row has no `model_args` to carry it.
  case rowTakesNoModel
  /// Standing is required but no file/argument carrier is configured.
  case rowTakesNoStanding
  /// The row's `standing_file` is not a template a carrier name can be read
  /// from. Refused rather than launched against a guessed path.
  case standingFileNotATemplate
  /// The dispatch has standing prose and nowhere private to put the carrier.
  case standingCarrierUnavailable
  /// The dispatch named an effort and the row has no `effort_args`.
  case rowTakesNoEffort
  /// The dispatch is a follow-up and the row has no `resume_args`.
  case rowCannotResume
  /// The task is empty, and an empty task is a dispatch with nothing to do.
  case emptyTask
}
