import CoworkRecords

/// Everything one launch needs beyond the row: who is asking, what for, and
/// the choices the pure pieces are built from.
/// `Codable` because a session asks for a launch across a socket, and the ask
/// is one line of JSON. Nothing here is derived from the process that decodes
/// it: what the session said is what the daemon acts on.
public struct LaunchRequest: Sendable, Codable {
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
  ) {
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
