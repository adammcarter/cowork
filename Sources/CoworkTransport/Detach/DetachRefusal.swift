/// Why a daemon could not detach. A daemon nothing can address is worse than
/// no daemon: it holds the lock, serves every session on the machine, and
/// cannot be stopped by anything but its program name — which reaches somebody
/// else's cowork too.
public enum DetachRefusal: Error, Equatable, CustomStringConvertible {
  case couldNotTakeSession(reason: String)
  case couldNotSayWhoIsServing(path: String, reason: String)

  public var description: String {
    switch self {
    case let .couldNotTakeSession(reason):
      "cowork could not take its own session: \(reason)"
    case let .couldNotSayWhoIsServing(path, reason):
      "cowork could not write which process is serving to \(path): \(reason)"
    }
  }
}
