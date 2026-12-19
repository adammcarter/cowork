/// What an output store refuses, by name.
public enum OutputStoreFailure: Codable, Error, Equatable, Sendable {
  /// No record directory to write beside; the record comes first.
  case noSuchDispatch(DispatchID)
  case alreadySealed(DispatchID)
  case notSealed(DispatchID)
  /// The root-wide live retention commitment cannot cover this dispatch's
  /// rings. Refused before a worker exists rather than trimmed afterwards.
  case retentionRefused(DispatchID, String)
  case unreadable(DispatchID, String)
  case unwritable(DispatchID, String)
}
