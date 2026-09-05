/// What a store refuses, by name.
public enum RecordStoreFailure: Error, Equatable, Sendable {
  case alreadyExists(DispatchID)
  case notFound(DispatchID)
  case alreadyEnded(DispatchID)
  case stillRunning(DispatchID)
  /// The disk or the bytes on it would not cooperate. The words are the system's.
  case unreadable(DispatchID?, String)
  case unwritable(DispatchID?, String)
}
