// Missing wire fields mean unrecorded choices; false is an explicit choice.
// swiftlint:disable discouraged_optional_boolean
import CoworkConfig
import CoworkRecords

/// Everything one launch needs beyond the row: who is asking, what for, and
/// the choices the pure pieces are built from.
/// `Codable` because a session asks for a launch across a socket, and the ask
/// is one line of JSON. Nothing here is derived from the process that decodes
/// it: what the session said is what the daemon acts on.
public struct LaunchRequest: RequestCopying, Sendable, Codable {
  /// New MCP callers require evidence; absent on the historical raw-wire contract.
  public var requireProvenInheritance: Bool?
  /// Nil for fresh launches, false for explicitly unproven historical inheritance.
  public var predecessorInheritanceProven: Bool?
  public var workspaceSpecified: Bool?
  public var tags: [String]?
  public var workers: Attachment?
  public var attachmentProvenance: AttachmentProvenance?
  public var teardown: TeardownPolicy?
  public var provisionWorkspace: Bool?
  public var acknowledgeChangedBackend: BackendTransition?
  /// What this launch is attempting to continue, and the handle it was sent
  /// with. Set by inheritance; a caller cannot state it.
  public var continuationAttempt: ContinuationAttempt?
  /// Whether a handle this launch issues may ever be witnessed. Set by
  /// inheritance; `nil` is a launch that begins a chain, which is proven.
  public var inheritedContinuationWitness: ContinuationWitness?
  public var inheritedStandingPresence: Bool?
  public var toolServersSpecified: Bool?
  public var inheritedIsolatedHome: IsolatedHomeLease?
  public var inheritedWorkspace: WorkspaceLease?
  public var conversation: ConversationMode?
  /// What the dispatch itself asked for. Only `bypass` is ever stated: every
  /// other posture is the row's to declare, not a caller's to choose.
  public var approval: ApprovalPosture?
  public var id: DispatchID
  public var intent: String
  public var origin: Origin
  public var invocation: InvocationRequest
  /// The provider the dispatch names on a fronting row, if any.
  public var provider: String?
  public var toolServers: [ToolServerRequest]
  /// Text written to the row's standing file before launch, if the row has one.
  public var standingText: String?
  /// Whether the workspace in the invocation request is one cowork provisioned.
  public var workspaceProvisioned: Bool
  /// The role tool that composed this dispatch, when one did.
  public var role: RoleProvenance?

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
    continuationAttempt: ContinuationAttempt? = nil,
    inheritedContinuationWitness: ContinuationWitness? = nil,
    role: RoleProvenance? = nil,
    approval: ApprovalPosture? = nil,
  ) {
    self.continuationAttempt = continuationAttempt
    self.inheritedContinuationWitness = inheritedContinuationWitness
    self.approval = approval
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
    self.role = role
  }
}

extension LaunchRequest {
  var invocationForLaunch: InvocationRequest {
    invocation.updating { $0.hasStandingText = standingText != nil }
  }

  func placed(in workspace: WorkspaceLease) -> LaunchRequest {
    updating {
      $0.invocation = invocation.updating { $0.workspace = workspace.path }
      $0.workspaceProvisioned = true
      $0.inheritedWorkspace = workspace
    }
  }
}

// swiftlint:enable discouraged_optional_boolean
