// Missing wire fields mean unrecorded choices; false is an explicit choice.
// swiftlint:disable discouraged_optional_boolean
import CoworkConfig
import CoworkRecords

/// Everything one launch needs beyond the row: who is asking, what for, and
/// the choices the pure pieces are built from.
/// `Codable` because a session asks for a launch across a socket, and the ask
/// is one line of JSON. Nothing here is derived from the process that decodes
/// it: what the session said is what the daemon acts on.
public struct LaunchRequest: Sendable, Codable {
  /// New MCP callers require evidence; absent on the historical raw-wire contract.
  public let requireProvenInheritance: Bool?
  /// Nil for fresh launches, false for explicitly unproven historical inheritance.
  public let predecessorInheritanceProven: Bool?
  public let workspaceSpecified: Bool?
  public let tags: [String]?
  public let workers: Attachment?
  public let attachmentProvenance: AttachmentProvenance?
  public let teardown: TeardownPolicy?
  public let provisionWorkspace: Bool?
  public let acknowledgeChangedBackend: BackendTransition?
  public let inheritedStandingPresence: Bool?
  public let toolServersSpecified: Bool?
  public let inheritedIsolatedHome: IsolatedHomeLease?
  public let inheritedWorkspace: WorkspaceLease?
  public let conversation: ConversationMode?
  public let id: DispatchID
  public let intent: String
  public let origin: Origin
  public let invocation: InvocationRequest
  /// The provider the dispatch names on a fronting row, if any.
  public let provider: String?
  public let toolServers: [ToolServerRequest]
  /// Text written to the row's standing file before launch, if the row has one.
  public let standingText: String?
  /// Whether the workspace in the invocation request is one cowork provisioned.
  public let workspaceProvisioned: Bool

  public init(
    id: DispatchID,
    intent: String,
    origin: Origin,
    invocation: InvocationRequest,
    provider: String? = nil,
    toolServers: [ToolServerRequest] = [],
    standingText: String? = nil,
    workspaceProvisioned: Bool = false,
    conversation: ConversationMode? = nil,
    tags: [String]? = nil,
    workers: Attachment? = nil,
    attachmentProvenance: AttachmentProvenance? = nil,
    teardown: TeardownPolicy? = nil,
    provisionWorkspace: Bool? = nil,
    acknowledgeChangedBackend: BackendTransition? = nil,
    inheritedStandingPresence: Bool? = nil,
    toolServersSpecified: Bool? = nil,
    inheritedIsolatedHome: IsolatedHomeLease? = nil,
    inheritedWorkspace: WorkspaceLease? = nil,
    workspaceSpecified: Bool? = nil,
    requireProvenInheritance: Bool? = nil,
    predecessorInheritanceProven: Bool? = nil,

  ) {
    self.requireProvenInheritance = requireProvenInheritance
    self.predecessorInheritanceProven = predecessorInheritanceProven
    self.workspaceSpecified = workspaceSpecified
    self.tags = tags
    self.workers = workers
    self.attachmentProvenance = attachmentProvenance
    self.teardown = teardown
    self.provisionWorkspace = provisionWorkspace
    self.acknowledgeChangedBackend = acknowledgeChangedBackend
    self.inheritedStandingPresence = inheritedStandingPresence
    self.toolServersSpecified = toolServersSpecified
    self.inheritedIsolatedHome = inheritedIsolatedHome
    self.inheritedWorkspace = inheritedWorkspace
    self.conversation = conversation
    self.id = id
    self.intent = intent
    self.origin = origin
    self.invocation = invocation
    self.provider = provider
    self.toolServers = toolServers
    self.standingText = standingText
    self.workspaceProvisioned = workspaceProvisioned
  }
}

extension LaunchRequest {
  func placed(in workspace: WorkspaceLease) -> LaunchRequest {
    LaunchRequest(
      id: id,
      intent: intent,
      origin: origin,
      invocation: InvocationRequest(
        task: invocation.task,
        model: invocation.model,
        effort: invocation.effort,
        workspace: workspace.path,
        resume: invocation.resume,
        hasStandingText: invocation.hasStandingText,
      ),
      provider: provider,
      toolServers: toolServers,
      standingText: standingText,
      workspaceProvisioned: true,
      conversation: conversation,
      tags: tags,
      workers: workers,
      attachmentProvenance: attachmentProvenance,
      teardown: teardown,
      provisionWorkspace: provisionWorkspace,
      acknowledgeChangedBackend: acknowledgeChangedBackend,
      inheritedStandingPresence: inheritedStandingPresence,
      toolServersSpecified: toolServersSpecified,
      inheritedIsolatedHome: inheritedIsolatedHome,
      inheritedWorkspace: workspace,
      workspaceSpecified: workspaceSpecified,
      requireProvenInheritance: requireProvenInheritance,
      predecessorInheritanceProven: predecessorInheritanceProven,
    )
  }
}

// swiftlint:enable discouraged_optional_boolean
