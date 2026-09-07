import CoworkRecords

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
