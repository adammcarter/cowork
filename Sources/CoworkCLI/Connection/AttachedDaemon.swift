import CoworkContract
import CoworkDaemon
import CoworkTools
import CoworkTransport

actor AttachedDaemon: DaemonCalling, LinkEnding {
  let underlying: any DaemonLink
  let greeting: Greeting
  init(_ underlying: any DaemonLink, greeting: Greeting) {
    self.underlying = underlying
    self.greeting = greeting
  }

  func attach(_ hello: SessionHello) -> Greeting {
    greeting
  }

  func call(_ ask: SessionAsk) async throws -> RegistryResult {
    try await underlying.call(ask)
  }

  func ended() async -> LinkEnd {
    await underlying.ended()
  }

  func close() async {
    await underlying.close()
  }
}
