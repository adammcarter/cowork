import CoworkContract
import CoworkFiles

/// A `[cli.<id>]` row, as loaded.
public struct CLI: CLIDescribing {
  /// The program. Naming a path READS the file there, because the identity
  /// below is about this path: a digest left over from a path the row no longer
  /// names would refuse a launch nobody tampered with.
  public var executable: String {
    didSet { executableDigest = ExecutableImage.digest(of: executable) }
  }

  /// Which bytes were at `executable` when this row named it, or nil when
  /// nothing was there. Derived, never supplied.
  public private(set) var executableDigest: String?
  public var args: [String]
  public var modelArgs: [String]?
  /// Exact model IDs admitted by this row, or nil for an unrestricted row.
  public var allowedModels: [String]?
  public var effortArgs: [String]?
  public var workspaceArgs: [String]?
  public var resumeArgs: [String]?
  public var credentialEnvironment: String?
  public var credential: CredentialReference?
  public var providers: [String] = []
  public var timeoutSeconds: Int?
  public var attachment: Attachment?
  public var taskDelivery: TaskDelivery
  /// The safe posture until a loaded row says otherwise. Configuration must
  /// declare it; a row built in code can never reach `bypass` by omission.
  public var approval: ApprovalPosture = .auto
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
  public var mcpProtocol: String?
  public var mcpVariable: String?
  public var mcpVariableFormat: ToolServerVariableFormat?
  public var mcpVariableBase: String?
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
    executableDigest = ExecutableImage.digest(of: executable)
    self.args = args
    self.taskDelivery = taskDelivery
    self.output = output
    self.verdict = verdict
  }
}
