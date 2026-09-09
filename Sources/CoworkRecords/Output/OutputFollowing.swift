import Foundation

/// Bounded reads at absolute offsets from already-redacted durable streams.
public protocol OutputFollowing: Sendable {
  func tail(_ stream: WorkerStream, of id: DispatchID, after: Int, limit: Int) async throws
    -> CapturedOutput
}

public func outputFollower(root: URL) -> any OutputFollowing {
  FileOutputFollower(root: root)
}
