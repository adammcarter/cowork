public protocol DaemonControlling: Sendable {
  func process(at configuration: String) async throws -> Int32?
  func signal(_ process: Int32) async throws
  func alive(_ process: Int32) async -> Bool
}

public func daemonStatus(
  using control: any DaemonControlling,
  socket: String,
) async throws -> String {
  guard let pid = try await control.process(at: socket) else { return "cowork: not running" }
  return "cowork: running (pid \(pid))"
}

public func stopDaemon(
  using control: any DaemonControlling,
  socket: String,
  delay: Duration = .milliseconds(100),
  clock: any Clock<Duration> = ContinuousClock(),
) async throws {
  guard let pid = try await control.process(at: socket) else { return }
  try await control.signal(pid)
  for _ in 0 ..< 300 {
    if await !control.alive(pid) {
      return
    }
    try await clock.sleep(for: delay)
  }
  throw BinaryFailure(message: "cowork: daemon did not stop within 30 seconds", status: 69)
}
