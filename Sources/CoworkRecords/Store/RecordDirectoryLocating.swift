import CoworkContract
import Foundation

/// Locates private per-dispatch files without exposing a concrete record store.
public protocol RecordDirectoryLocating: Sendable {
  func recordDirectory(for id: DispatchID) -> URL?
  /// Where this dispatch's standing carrier goes. Cowork's own ground, never
  /// the user's tree, and never shared with another dispatch.
  func standingDirectory(for id: DispatchID) -> URL?
}

public extension RecordDirectoryLocating {
  func recordDirectory(for _: DispatchID) -> URL? {
    nil
  }

  func standingDirectory(for _: DispatchID) -> URL? {
    nil
  }
}
