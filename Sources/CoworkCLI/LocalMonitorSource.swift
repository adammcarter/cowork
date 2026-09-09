import CoworkRecords
import Foundation

struct LocalMonitorSource: MonitorReading {
  let root: URL
  var recordsRoot: String {
    root.path
  }

  func tail(
    _ stream: WorkerStream,
    of id: DispatchID,
    after: Int,
    limit: Int,
  ) async throws -> CapturedOutput {
    try await outputFollower(root: root).tail(stream, of: id, after: after, limit: limit)
  }

  func resolve(_ token: String) async throws -> DispatchID? {
    if let id = DispatchID(token),
       try await FileRecordStore(root: root).read(id) != nil
    {
      return id
    }
    guard !token.contains("/"), token != ".", token != ".." else { return nil }
    let path = root.appending(path: ".monitors").appending(path: token)
    guard FileManager.default.fileExists(atPath: path.path) else { return nil }
    return try DispatchID(String(contentsOf: path, encoding: .utf8)
      .trimmingCharacters(in: .whitespacesAndNewlines))
  }

  func records(session: String?, ids: [DispatchID]) async throws -> [Record] {
    let store = FileRecordStore(root: root)
    if let session {
      return try await store.list(session: session)
    }
    var found: [Record] = []
    for id in ids {
      guard let record = try await store.read(id) else {
        throw BinaryFailure(message: "monitor: dispatch disappeared: \(id.value)", status: 66)
      }
      found.append(record)
    }
    return found
  }

  func size(_ stream: WorkerStream, of id: DispatchID) async throws -> Int {
    if id.isLegacy {
      let output: any LegacyOutputReading = FileLegacyOutputReader(root: root)
      return try await output.read(stream, of: id).count
    }
    // What the channel received, not what is still held: bytes a ceiling took
    // arrived all the same, and a count that fell back would read as an arrival
    // the next time one landed.
    let captured = try await FileOutputStore(root: root).read(stream, of: id)
    return captured.droppedBytes + captured.bytes.count
  }
}

public func localMonitorSource(root: URL) -> any MonitorReading {
  LocalMonitorSource(root: root)
}
