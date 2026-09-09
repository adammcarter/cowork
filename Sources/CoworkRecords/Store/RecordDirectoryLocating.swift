import Foundation

/// Locates private per-dispatch files without exposing a concrete record store.
public protocol RecordDirectoryLocating: Sendable {
  func recordDirectory(for id: DispatchID) -> URL?
}

public extension RecordDirectoryLocating {
  func recordDirectory(for _: DispatchID) -> URL? {
    nil
  }
}
