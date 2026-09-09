import CoworkDaemon
import CoworkTools
import CoworkTransport

actor AttachedDaemon: DaemonCalling {
  let underlying: any DaemonCalling
  let greeting: Greeting
  init(_ underlying: any DaemonCalling, greeting: Greeting) {
    self.underlying = underlying
    self.greeting = greeting
  }

  func attach(_ hello: SessionHello) -> Greeting {
    greeting
  }

  func call(_ ask: SessionAsk) async throws -> RegistryResult {
    try await underlying.call(ask)
  }

  func close() async {
    await underlying.close()
  }
}
