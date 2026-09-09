/// A `[cli.<id>]` row, as loaded.
public struct CLI: CLIDescribing {
  public var executable: String
  public var args: [String]
  public var modelArgs: [String]?
  public var effortArgs: [String]?
  public var workspaceArgs: [String]?
  public var resumeArgs: [String]?
  public var credentialEnvironment: String?
  public var credential: CredentialReference?
  public var providers: [String] = []
  public var timeoutSeconds: Int?
  public var attachment: Attachment?
  public var taskDelivery: TaskDelivery
  public var standingFile: String?
  public var standingArgs: [String]?
  public var output: OutputMode
  public var verdict: VerdictRule
  public var continuationField: String?
  public var mcpArgs: [String]?
  public var mcpServerArgs: [String]?
  public var mcpEnvArgs: [String]?
  public var mcpFile: String?
  public var mcpFileFormat: ToolServerFileFormat?
  public var environment: [String: String] = [:]
  public var models: (any ModelListingDescribing)?
  public var isolation: (any IsolationDescribing)?
  public var session: (any SessionDescribing)?

  /// The five things every row must say; everything else is set afterwards.
  public init(
    executable: String,
    args: [String],
    taskDelivery: TaskDelivery,
    output: OutputMode,
    verdict: VerdictRule,
  ) {
    self.executable = executable
    self.args = args
    self.taskDelivery = taskDelivery
    self.output = output
    self.verdict = verdict
  }
}
