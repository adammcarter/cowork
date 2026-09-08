import CoworkWire

/// Supplies an answer without a ledger, socket or worker.
public struct ScriptedRegistry: RegistryAnswering {
  public let response: SessionAnswer?

  public init(_ response: SessionAnswer?) {
    self.response = response
  }

  public func close() async {}

  public func answer(_ ask: SessionAsk) async -> SessionAnswer? {
    response
  }
}
