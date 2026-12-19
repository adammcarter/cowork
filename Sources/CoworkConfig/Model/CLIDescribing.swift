import CoworkContract

/// One `[cli.<id>]` row: a program run as a worker, and the whole truth about
/// how to start it, hand it the task, read its answer and judge it.
public protocol CLIDescribing: Sendable {
  var executable: String { get }
  /// A digest of the bytes that were at `executable` when this row was
  /// admitted, re-read immediately before the spawn so a file that replaced the
  /// reviewed one is refused rather than launched under the same name.
  ///
  /// `nil` means no baseline: the path held nothing when the snapshot looked,
  /// or the row was built by a caller that never took one.
  var executableDigest: String? { get }
  var args: [String] { get }
  var modelArgs: [String]? { get }
  /// Exact model IDs this row may run. Nil leaves model choice unrestricted.
  var allowedModels: [String]? { get }
  var effortArgs: [String]? { get }
  var workspaceArgs: [String]? { get }
  var resumeArgs: [String]? { get }
  var credentialEnvironment: String? { get }
  var credential: CredentialReference? { get }
  var providers: [String] { get }
  var timeoutSeconds: Int? { get }
  var attachment: Attachment? { get }
  var taskDelivery: TaskDelivery { get }
  /// The posture this row's `args` implement. Declared by the row's author;
  /// the loader refuses a row that leaves it unsaid.
  var approval: ApprovalPosture { get }
  var standingFile: String? { get }
  var standingArgs: [String]? { get }
  var output: OutputMode { get }
  var verdict: VerdictRule { get }
  var continuationField: String? { get }
  var mcpArgs: [String]? { get }
  var mcpServerArgs: [String]? { get }
  var mcpEnvArgs: [String]? { get }
  var mcpFile: String? { get }
  var mcpFileFormat: ToolServerFileFormat? { get }
  /// The environment variable a program reads its servers from, as one JSON
  /// document, or nil for a row that takes them some other way.
  var mcpVariable: String? { get }
  var mcpVariableFormat: ToolServerVariableFormat? { get }
  /// The row's own JSON object the servers are put beside, or nil for none.
  var mcpVariableBase: String? { get }
  /// The MCP revision this program's client opens a server with, as measured,
  /// or nil when nobody has said.
  var mcpProtocol: String? { get }
  var environment: [String: String] { get }
  var models: (any ModelListingDescribing)? { get }
  var isolation: (any IsolationDescribing)? { get }
  var session: (any SessionDescribing)? { get }
}

public extension CLIDescribing {
  var allowedModels: [String]? {
    nil
  }

  var credentialEnvironment: String? {
    nil
  }

  var executableDigest: String? {
    nil
  }

  var mcpProtocol: String? {
    nil
  }

  var mcpVariable: String? {
    nil
  }

  var mcpVariableFormat: ToolServerVariableFormat? {
    nil
  }

  var mcpVariableBase: String? {
    nil
  }

  /// The same four carriers the launch contract accepts.
  var supportsToolServers: Bool {
    mcpArgs != nil || mcpServerArgs != nil || mcpFile != nil || mcpVariable != nil
  }
}
