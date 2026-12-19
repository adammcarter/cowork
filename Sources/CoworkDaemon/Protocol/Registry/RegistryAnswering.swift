import CoworkContract
import CoworkTransport

/// One connection's durable registry requests and captured page view.
public protocol RegistryAnswering: Sendable {
  func close() async
  func answer(_ ask: SessionAsk) async -> SessionAnswer?
}
