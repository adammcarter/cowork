import CoworkConfig
import CoworkContract
import CoworkRecords

/// One running launch.
public protocol LaunchHandle: Sendable {
  var id: DispatchID { get }
  /// Frozen launch choice; nil only for handles without recorded launch facts.
  var attachment: Attachment? { get }
  /// Stops the worker and ends the record as cancelled. Nothing happens if the
  /// record has already ended.
  func cancel() async
  func sessionDetached() async
  /// Returns once the record has been ended and the output sealed, however it
  /// ended. A storage failure throws a fault rather than announcing completion.
  func settled() async throws(SettlementFault) -> Ending
}

public extension LaunchHandle {
  var attachment: Attachment? {
    nil
  }

  func sessionDetached() async {
    await cancel()
  }
}
