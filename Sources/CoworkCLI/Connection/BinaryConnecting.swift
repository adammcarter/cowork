import CoworkContract
import CoworkDaemon
import CoworkTools
import CoworkTransport

public protocol BinaryConnecting: Sendable {
  func open(_ hello: SessionHello) async throws -> (any DaemonLink)?
  func start(_ hello: SessionHello) async throws
  func startupStatus() async -> Int32?
}
