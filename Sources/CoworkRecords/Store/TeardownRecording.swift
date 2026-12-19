import CoworkContract
import Foundation

/// Persists already-redacted hook diagnostics before completion.
public protocol TeardownRecording: Sendable {
  func recordTeardown(_ id: DispatchID, stdout: Data, stderr: Data) async throws(RecordStoreFailure)
}

public extension TeardownRecording {
  func recordTeardown(
    _ id: DispatchID,
    stdout: Data,
    stderr: Data,
  ) async throws(RecordStoreFailure) {
    throw .unwritable(id, "teardown storage unavailable")
  }
}
