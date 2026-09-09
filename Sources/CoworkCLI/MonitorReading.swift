import CoworkRecords

public protocol MonitorReading: Sendable {
  /// Which records root this source reads, said in the words the caller gave.
  ///
  /// A watch that resolves nothing has two causes a reader must tell apart: a
  /// root that was wrong, and a dispatch that has ended. Neither is recoverable
  /// from the other, so the diagnostic names both, and the root has to come
  /// from the thing that did the searching rather than from a caller's memory.
  var recordsRoot: String { get }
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
