/// What one dispatch asks of a row: the task, and the choices the caller made.
public struct InvocationRequest: RequestCopying, Equatable, Sendable, Codable {
  public var task: String
  public var model: String?
  public var effort: String?
  /// The directory the worker works in, already granted and spelled the way
  /// the kernel spells it. Nil when the worker stays where cowork is.
  public var workspace: String?
  /// Process cwd fallback, never a workspace grant or a template value.
  public var fallbackWorkingDirectory: String?
  /// The handle from an earlier dispatch, for a follow-up.
  public var resume: String?
  /// Whether the dispatch supplies standing text. A row's standing file and its
  /// args are used only when there is text to write; declaring them is not
  /// asking for them.
  public var hasStandingText: Bool
  /// Where this dispatch's carrier goes: cowork's own directory for it, filled
  /// in by the launcher. Absent means there is nowhere private to write one.
  public var standingDirectory: String?

  public init(
    task: String,
    model: String? = nil,
    effort: String? = nil,
    workspace: String? = nil,
    resume: String? = nil,
    hasStandingText: Bool = false,
    fallbackWorkingDirectory: String? = nil,
    standingDirectory: String? = nil,
  ) {
    self.task = task
    self.model = model
    self.effort = effort
    self.workspace = workspace
    self.fallbackWorkingDirectory = fallbackWorkingDirectory
    self.resume = resume
    self.hasStandingText = hasStandingText
    self.standingDirectory = standingDirectory
  }
}
