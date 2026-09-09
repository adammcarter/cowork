/// What one dispatch asks of a row: the task, and the choices the caller made.
public struct InvocationRequest: Equatable, Sendable, Codable {
  public let task: String
  public let model: String?
  public let effort: String?
  /// The directory the worker works in, already granted and spelled the way
  /// the kernel spells it. Nil when the worker stays where cowork is.
  public let workspace: String?
  /// Process cwd fallback, never a workspace grant or a template value.
  public let fallbackWorkingDirectory: String?
  /// The handle from an earlier dispatch, for a follow-up.
  public let resume: String?
  /// Whether the dispatch supplies standing text. A row's standing file and its
  /// args are used only when there is text to write; declaring them is not
  /// asking for them.
  public let hasStandingText: Bool

  public init(
    task: String,
    model: String? = nil,
    effort: String? = nil,
    workspace: String? = nil,
    resume: String? = nil,
    hasStandingText: Bool = false,
    fallbackWorkingDirectory: String? = nil,
  ) {
    self.task = task
    self.model = model
    self.effort = effort
    self.workspace = workspace
    self.fallbackWorkingDirectory = fallbackWorkingDirectory
    self.resume = resume
    self.hasStandingText = hasStandingText
  }
}
