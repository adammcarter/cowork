import CoworkDaemon
import CoworkTools
import CoworkTransport

public protocol BinaryConnecting: Sendable {
  func open(_ hello: SessionHello) async throws -> (any DaemonCalling)?
  func start(_ hello: SessionHello) async throws
  func startupStatus() async -> Int32?
}
