import CoworkRecords
import CoworkTransport
import Foundation

/// Legacy compatibility is read-only, so root inspection precedes even serving locks.
struct NativeRecordsLock {
  let root: String
  let locking: any Locking

  func take(for configuration: String) async throws(LockRefusal) -> any LockHolding {
    do { try LegacyRecordRoot(root: URL(filePath: root)).requireNative() } catch {
      throw .unreachable(path: root, reason: "\(error)")
    }
    return try await locking.take(for: configuration)
  }
}
