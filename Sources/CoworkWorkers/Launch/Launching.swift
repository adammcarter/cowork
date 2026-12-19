import CoworkContract
import CoworkRecords

/// Starts a worker for a dispatch and settles it. Everything above Workers
/// depends on this; the tests stand fakes behind every seam it uses.
public protocol Launching: Sendable {
  /// Creates the record, writes what the row needs, starts the process and
  /// returns once it is running. The record is running by then and ends by
  /// itself when the worker does; `cancel` ends it early.
  func launch(_ request: LaunchRequest, as row: String) async throws(LaunchRefusal)
    -> any LaunchHandle
}
