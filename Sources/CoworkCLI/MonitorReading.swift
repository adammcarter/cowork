import CoworkRecords

public protocol MonitorReading: Sendable {
  func resolve(_ token: String) async throws -> DispatchID?
  func records(session: String?, ids: [DispatchID]) async throws -> [Record]
  func tail(_ stream: WorkerStream, of id: DispatchID, after: Int, limit: Int) async throws
    -> CapturedOutput
  func bytes(_ id: DispatchID) async throws -> Int
}

public extension MonitorReading {
  func tail(
    _ stream: WorkerStream,
    of id: DispatchID,
    after: Int,
    limit: Int,
  ) async throws -> CapturedOutput {
    .empty
  }
}
