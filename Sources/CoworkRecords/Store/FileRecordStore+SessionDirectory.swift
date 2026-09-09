import Foundation

public extension FileRecordStore {
  nonisolated func recordDirectory(for id: DispatchID) -> URL? {
    root.appending(path: "dispatches").appending(path: id.value)
  }
}
