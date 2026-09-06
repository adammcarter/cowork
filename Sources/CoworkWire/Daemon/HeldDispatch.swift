import CoworkRecords
import CoworkWorkers

/// One dispatch a daemon is holding, and which session it belongs to.
public struct HeldDispatch: Sendable {
  public let id: DispatchID
  /// The lineage root of the session that started it. Work belongs to the
  /// SESSION, not to whichever connection happened to start it.
  public let session: String
  /// Nothing to signal for a worker inherited from a daemon that is gone: its
  /// record is all this one has of it, and an ending written there is the only
  /// thing this daemon can honestly do for it.
  public let handle: (any LaunchHandle)?

  public init(id: DispatchID, session: String, handle: (any LaunchHandle)? = nil) {
    self.id = id
    self.session = session
    self.handle = handle
  }
}
