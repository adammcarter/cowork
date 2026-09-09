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
  ) {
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
  }
}
