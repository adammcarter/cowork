/// Why a lock was not taken. One of these is not a failure at all.
public enum LockRefusal: Error, Equatable, CustomStringConvertible {
  /// Somebody else is already serving this configuration, which is exactly
  /// what whoever started this cowork wanted. Not a failure.
  case alreadyServed(String)
  /// The lock itself could not be opened: no such directory, not ours, no
  /// room. This one IS a failure and has to be said.
  case unreachable(path: String, reason: String)

  public var description: String {
    switch self {
    case let .alreadyServed(path):
      "another cowork already holds \(path)"
    case let .unreachable(path, reason):
      "cowork could not take its lock at \(path): \(reason)"
    }
  }
}
