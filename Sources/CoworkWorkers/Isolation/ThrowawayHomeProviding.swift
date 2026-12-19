import CoworkConfig
import Foundation

/// Homes for a row's own program run briefly outside any dispatch, such as
/// its model listing: made as a dispatch's would be, and gone once the run
/// has ended, however it ended.
public protocol ThrowawayHomeProviding: Sendable {
  /// Runs `body` with every variable `isolation` sets, each on a fresh directory.
  func withHomes<Value: Sendable>(
    for isolation: any IsolationDescribing,
    _ body: ([String: String]) async throws -> Value,
  ) async throws -> Value
}

public func throwawayHomes(
  scratch: URL = FileManager.default.temporaryDirectory,
) -> any ThrowawayHomeProviding {
  TemporaryIsolatedHomes(scratch: scratch)
}
