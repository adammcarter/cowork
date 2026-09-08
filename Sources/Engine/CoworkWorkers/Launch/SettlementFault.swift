import CoworkRecords

/// Completion could not be established. A fault never invents an ending for
/// the ledger: callers can inspect the unchanged record and retry storage later.
public enum SettlementFault: Codable, Error, Equatable, Sendable, CustomStringConvertible {
  case ending(RecordStoreFailure)
  case output(OutputStoreFailure)
  case completion(RecordStoreFailure)
  case cleanup(String)
  case persisted(String)

  public var description: String {
    switch self {
    case let .ending(failure): "ending could not be recorded: \(failure)"
    case let .output(failure): "output could not be completed: \(failure)"
    case let .cleanup(message): "launch files could not be cleaned: \(message)"
    case let .persisted(message): message
    case let .completion(failure): "completion could not be recorded: \(failure)"
    }
  }
}
