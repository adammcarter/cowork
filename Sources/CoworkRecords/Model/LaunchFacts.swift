import CoworkFiles

/// Present only when the complete launch snapshot was recorded. Nil fields here
/// are proven absences, except attachmentProvenance: nil predates provenance recording.
/// A missing LaunchFacts on an old record is unproven.
public struct LaunchFacts: Sendable, Codable, Equatable {
  public var isolatedHome: IsolatedHomeLease?
  public let model: String?
  public let effort: String?
  public let workspace: String?
  public let toolServers: [StoredToolServer]
  public let standingPresent: Bool
  public let backendFingerprint: String
  public let workers: String
  public let attachmentProvenance: AttachmentProvenance?
  public let provider: String?
  public let provisionedWorkspace: WorkspaceLease?
  public let teardown: TeardownPolicy?
  /// The fields the fingerprint was taken over, so a refusal can say which one
  /// moved. Absent on a record sealed before snapshots were kept; such a record
  /// still refuses a changed backend, with both fingerprints and no diff rather
  /// than an invented one.
  public var backendSnapshot: BackendSnapshot?
  /// What this dispatch was launched to continue, if anything. Frozen here for
  /// the reason the fingerprint is: a later process holding nothing but the
  /// file has to be able to read what was attempted.
  public let continuationAttempt: ContinuationAttempt?
  /// Whether a handle issued HERE may ever be witnessed. Absent on a record
  /// sealed before the witness existed, which reads as `proven`.
  public let continuationWitness: ContinuationWitness?
  /// Which role composed this dispatch, when one did.
  public let role: RoleProvenance?
  /// The posture the row declared, and the one the dispatch asked for. Nil on
  /// an endpoint dispatch, which has no row to declare one, and on a record
  /// written before postures were recorded.
  public let approvalDeclared: String?
  public let approvalRequested: String?
  /// Where cowork's own denial rule reached this worker: `carrier` when the
  /// row could carry standing text, `task` when it could not.
  public let standingRule: String?
  public init(
    isolatedHome: IsolatedHomeLease? = nil,
    model: String? = nil,
    effort: String? = nil,
    workspace: String? = nil,
    toolServers: [StoredToolServer] = [],
    standingPresent: Bool = false,
    backendFingerprint: String,
    workers: String,
    attachmentProvenance: AttachmentProvenance? = nil,
    provider: String? = nil,
    provisionedWorkspace: WorkspaceLease? = nil,
    teardown: TeardownPolicy? = nil,
    backendSnapshot: BackendSnapshot? = nil,
    continuationAttempt: ContinuationAttempt? = nil,
    continuationWitness: ContinuationWitness? = nil,
    role: RoleProvenance? = nil,
    approvalDeclared: String? = nil,
    approvalRequested: String? = nil,
    standingRule: String? = nil,
  ) {
    self.backendSnapshot = backendSnapshot
    self.continuationAttempt = continuationAttempt
    self.continuationWitness = continuationWitness
    self.approvalDeclared = approvalDeclared
    self.approvalRequested = approvalRequested
    self.standingRule = standingRule
    self.isolatedHome = isolatedHome
    self.model = model
    self.effort = effort
    self.workspace = workspace
    self.toolServers = toolServers
    self.standingPresent = standingPresent
    self.backendFingerprint = backendFingerprint
    self.workers = workers
    self.attachmentProvenance = attachmentProvenance
    self.provider = provider
    self.provisionedWorkspace = provisionedWorkspace
    self.teardown = teardown
    self.role = role
  }
}
