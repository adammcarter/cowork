import CoworkRecords

public protocol MonitorReading: Sendable {
  func resolve(_ token: String) async throws -> DispatchID?
  func records(session: String?, ids: [DispatchID]) async throws -> [Record]
  func bytes(_ id: DispatchID) async throws -> Int
}
