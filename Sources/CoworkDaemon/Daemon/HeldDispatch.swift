import CoworkContract
import CoworkRecords
import CoworkTransport
import CoworkWorkers

/// One dispatch a daemon is holding, and which session it belongs to.
public struct HeldDispatch: Sendable {
  public let attached: Bool
  public let id: DispatchID
  /// The lineage root of the session that started it. Work belongs to the
  /// SESSION, not to whichever connection happened to start it.
  public let session: String
  /// A launch or adoption handle. Nil only while reserving a launch or for a
  /// legacy record written without a process identity.
  public let handle: (any LaunchHandle)?

  public init(
    id: DispatchID,
    session: String,
    handle: (any LaunchHandle)? = nil,
    attached: Bool = false,
  ) {
    self.attached = attached
    self.id = id
    self.session = session
    self.handle = handle
  }
}

extension HeldDispatch {
  init(record: Record, handle: any LaunchHandle) {
    self.init(
      id: record.id,
      session: record.origin.session,
      handle: handle,
      attached: record.launchFacts?.workers == "attached",
    )
  }
}
