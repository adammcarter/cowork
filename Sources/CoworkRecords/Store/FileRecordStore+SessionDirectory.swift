import CoworkContract
import Foundation

public extension FileRecordStore {
  nonisolated func recordDirectory(for id: DispatchID) -> URL? {
    root.appending(path: "dispatches").appending(path: id.value)
  }

  /// `<root>/standing/<id>/`, so the whole standing tree can be reconciled at
  /// startup by reading directory names, without walking every record.
  nonisolated func standingDirectory(for id: DispatchID) -> URL? {
    root.appending(path: "standing").appending(path: id.value)
  }
}
