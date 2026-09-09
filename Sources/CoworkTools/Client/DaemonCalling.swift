import CoworkDaemon
import CoworkTransport

/// One connection, introduced once, with independently cancellable client reads.
public protocol DaemonCalling: Sendable {
  func attach(_ hello: SessionHello) async throws -> Greeting
  func call(_ ask: SessionAsk) async throws -> RegistryResult
  func close() async
}

public func daemonClient(
  over channel: any ByteChannel,
  preservingGreeting: Bool = false,
) -> any DaemonCalling {
  DaemonClient(channel: channel, preservingGreeting: preservingGreeting)
}
