import CoworkDaemon
import CoworkTools
import CoworkTransport

public actor FakeBinaryDaemon: DaemonCalling {
  public private(set) var hellos: [SessionHello] = []
  public private(set) var acknowledgements = 0
  let greeting: Greeting
  public init(greeting: Greeting = .serving(notes: [], resuming: [])) {
    self.greeting = greeting
  }

  public func attach(_ hello: SessionHello) -> Greeting {
    hellos.append(hello)
    return greeting
  }

  public func call(_ ask: SessionAsk) -> RegistryResult {
    if case .showed = ask {
      acknowledgements += 1
    }
    return .malformed("fake")
  }

  public func close() {}
}
