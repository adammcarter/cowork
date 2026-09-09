/// What an output store refuses, by name.
public enum OutputStoreFailure: Codable, Error, Equatable, Sendable {
  /// No record directory to write beside; the record comes first.
  case noSuchDispatch(DispatchID)
  case alreadySealed(DispatchID)
  case notSealed(DispatchID)
  case unreadable(DispatchID, String)
  case unwritable(DispatchID, String)
}
