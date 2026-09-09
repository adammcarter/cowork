/// Why a cowork could not take the way in, said BY NAME.
///
/// None of these can be said to a session — there is no session yet — so each
/// one is a sentence a person reads on the terminal that started the daemon.
public enum SocketRefusal: Error, Equatable, CustomStringConvertible {
  /// A unix address is 104 bytes and no more, which a real path can miss: a
  /// records root under a temporary directory spends most of the budget before
  /// cowork adds anything. Refused rather than shortened — a truncated address
  /// is a DIFFERENT address, and quite possibly somebody else's.
  case pathTooLongForASocket(String, ceiling: Int)
  /// The run directory is reachable by somebody else. Everything that crosses
  /// this socket is one user's environment and one user's work.
  case theDirectoryIsNotOurs(String, mode: UInt16)
  case couldNotMakeTheDirectory(String, reason: String)
  case couldNotTakeTheAddress(String, reason: String)
  case couldNotAccept(reason: String)
  case theAdmissionQueueIsFull(limit: Int, count: Int)
  case connectionRefused(reason: String, count: Int)

  public var description: String {
    switch self {
    case let .pathTooLongForASocket(path, ceiling):
      "\(path) is \(path.utf8.count) bytes and a unix socket address may be at most "
        + "\(ceiling) — cowork will not shorten it into somebody else's address"
    case let .theDirectoryIsNotOurs(path, mode):
      "\(path) is not cowork's to serve from: it is mode "
        + String(mode & 0o777, radix: 8)
        + " and cowork's own run directory must be reachable by nobody else"
    case let .couldNotMakeTheDirectory(path, reason):
      "cowork could not make \(path): \(reason)"
    case let .couldNotTakeTheAddress(path, reason):
      "cowork could not take its socket at \(path): \(reason)"
    case let .connectionRefused(reason, count):
      "cowork refused \(count) connection(s): \(reason)"
    case let .theAdmissionQueueIsFull(limit, count):
      "cowork refused \(count) connection(s): theAdmissionQueueIsFull (limit \(limit))"
    case let .couldNotAccept(reason):
      "cowork could not accept a connection: \(reason)"
    }
  }
}
