import CoworkRecords

/// Nothing ever asks. The adopter for a cowork whose workers have no way to
/// stop and ask their caller anything, so that the rule is written down in one
/// place and switched on by supplying a different adopter rather than by an
/// `if` somewhere in the waiting.
public struct NoQuestions: QuestionWatching {
  public init() {}

  public func question(for _: DispatchID) -> Question? {
    nil
  }
}
