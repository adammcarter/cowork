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

/// One running launch.
public protocol LaunchHandle: Sendable {
  var id: DispatchID { get }
  /// Stops the worker and ends the record as cancelled. Nothing happens if the
  /// record has already ended.
  func cancel() async
  /// Returns once the record has been ended and the output sealed, however it
  /// ended.
  func settled() async -> Ending
}
