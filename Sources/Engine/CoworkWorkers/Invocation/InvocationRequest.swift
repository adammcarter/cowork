/// What one dispatch asks of a row: the task, and the choices the caller made.
public struct InvocationRequest: Equatable, Sendable {
  public let task: String
  public let model: String?
  public let effort: String?
  /// The directory the worker works in, already granted and spelled the way
  /// the kernel spells it. Nil when the worker stays where cowork is.
  public let workspace: String?
  /// The handle from an earlier dispatch, for a follow-up.
  public let resume: String?

  public init(
    task: String, model: String? = nil, effort: String? = nil, workspace: String? = nil,
    resume: String? = nil,
  ) {
    self.task = task
    self.model = model
    self.effort = effort
    self.workspace = workspace
    self.resume = resume
  }
}
