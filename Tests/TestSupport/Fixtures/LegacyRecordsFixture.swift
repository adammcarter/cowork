import Foundation

/// Synthetic legacy Stored JSON; never reads the developer's installation.
public struct LegacyRecordsFixture {
  public let root: TemporaryRoot
  public static let id = "d_12345678-1234-4321-ABCD-123456789ABC"
  public init(state: String = "succeeded") throws {
    root = try TemporaryRoot()
    let directory = root.url.appending(path: Self.id)
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700],
    )
    let record: [String: Any] = [
      "version": 10,
      "id": Self.id,
      "backend": "legacy/model",
      "task": "private original brief",
      "intent": "Old history 雪",
      "state": state,
      "verdictState": state,
      "root": "legacy-session",
      "workerPID": 999_999,
      "workerStartedSeconds": 1_700_000_000,
      "workerStartedMicroseconds": 0,
      "continuationHandle": "resume-token",
      "tags": ["history"],
    ]
    try JSONSerialization.data(withJSONObject: record)
      .write(to: directory.appending(path: "record.json"))
  }
}
