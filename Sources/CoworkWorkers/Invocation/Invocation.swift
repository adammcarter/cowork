/// Exactly how the worker would be started: the program, its arguments, where
/// it starts, and what it is fed.
public struct Invocation: Equatable, Sendable {
  public let executable: String
  public let arguments: [String]
  /// Appended after every launch option, including tool-server arguments.
  public let continuationArguments: [String]
  /// The directory the process starts in. The workspace when one was granted
  /// and the row has no `workspace_args` to say it with; otherwise nil, meaning
  /// wherever cowork is.
  public let workingDirectory: String?
  /// The task, when the row takes it on stdin rather than in an argument.
  public let stdinTask: String?
  /// The standing file's path, when the row writes one; the launcher fills it.
  public let standingFile: String?

  public init(
    executable: String,
    arguments: [String],
    continuationArguments: [String] = [],
    workingDirectory: String? = nil,
    stdinTask: String? = nil,
    standingFile: String? = nil,
  ) {
    self.executable = executable
    self.arguments = arguments
    self.continuationArguments = continuationArguments
    self.workingDirectory = workingDirectory
    self.stdinTask = stdinTask
    self.standingFile = standingFile
  }
}
