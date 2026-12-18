import CoworkDaemon

public extension MemorySession {
  /// Asks something the daemon answers in line on this connection, and returns
  /// true once it has: by then every ask made before it on this connection has
  /// been served to the end. False if the waiting test is cancelled first.
  @discardableResult
  func served(through request: String = "served") async -> Bool {
    ask(.sessionRoles(request: request))
    return await answer(for: request) != nil
  }
}
