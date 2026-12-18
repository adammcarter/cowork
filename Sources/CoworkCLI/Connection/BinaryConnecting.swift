import CoworkDaemon
import CoworkTools
import CoworkTransport

public protocol BinaryConnecting: Sendable {
  func open(_ hello: SessionHello) async throws -> (any DaemonLink)?
  func start(_ hello: SessionHello) async throws
  func startupStatus() async -> Int32?
  /// Stops the daemon this connection started, if it is still running: a
  /// connect given up part-way must not leave behind a daemon nobody asked for.
  func stopStarted() async
}
