public protocol MonitorWriting: Sendable {
  func line(_ value: String) async throws
}
