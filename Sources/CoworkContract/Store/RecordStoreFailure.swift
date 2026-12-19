/// What a store refuses, by name.
public enum RecordStoreFailure: Codable, Error, Equatable, Sendable {
  case alreadyExists(DispatchID)
  case notFound(DispatchID)
  case alreadyEnded(DispatchID)
  case alreadyCompleted(DispatchID)
  case stillRunning(DispatchID)
  case uncompleted(DispatchID)
  case custodyHeld(DispatchID)
  /// The disk or the bytes on it would not cooperate. The words are the system's.
  case unreadable(DispatchID?, String)
  case unwritable(DispatchID?, String)
}
