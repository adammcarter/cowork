import Foundation

/// The default workspace namespace follows the record store, never a caller's cwd.
public protocol WorkspaceLocating: Sendable {
  var workspaceRoot: URL? { get }
}
