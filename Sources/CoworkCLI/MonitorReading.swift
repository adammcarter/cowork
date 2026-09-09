import CoworkRecords

public protocol MonitorReading: Sendable {
  func resolve(_ token: String) async throws -> DispatchID?
  func records(session: String?, ids: [DispatchID]) async throws -> [Record]
  func tail(_ stream: WorkerStream, of id: DispatchID, after: Int, limit: Int) async throws
    -> CapturedOutput
  /// How many bytes this ONE channel has received. Per channel, because a count
  /// shared between them cannot say which of the two spoke.
  func size(_ stream: WorkerStream, of id: DispatchID) async throws -> Int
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
