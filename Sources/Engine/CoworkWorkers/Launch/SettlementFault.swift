import CoworkRecords

/// Completion could not be established. A fault never invents an ending for
/// the ledger: callers can inspect the unchanged record and retry storage later.
public enum SettlementFault: Error, Equatable, Sendable, CustomStringConvertible {
  case ending(RecordStoreFailure)
  case output(OutputStoreFailure)

  public var description: String {
    switch self {
    case let .ending(failure): "ending could not be recorded: \(failure)"
    case let .output(failure): "output could not be completed: \(failure)"
    }
  }
}
