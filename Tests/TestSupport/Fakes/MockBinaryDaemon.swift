import CoworkDaemon
import CoworkFailures
import CoworkTools
import CoworkTransport

public actor MockBinaryDaemon: DaemonCalling {
  public private(set) var hellos: [SessionHello] = []
  public private(set) var acknowledgements = 0
  /// Each acknowledgement as `<dispatch id>#<count>`, in the order it came.
  public private(set) var shown: [String] = []
  let greeting: Greeting
  public init(greeting: Greeting = .serving(notes: [], resuming: [])) {
    self.greeting = greeting
  }

  public func attach(_ hello: SessionHello) -> Greeting {
    hellos.append(hello)
    return greeting
  }

  public func call(_ ask: SessionAsk) -> RegistryResult {
    if case let .showed(_, id, count) = ask {
      acknowledgements += 1
      shown.append("\(id.value)#\(count)")
    }
    return .failed(DaemonRefusal.requestMalformed("fake").said)
  }

  public func close() {}
}
