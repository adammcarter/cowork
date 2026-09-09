import CoworkCLI
import CoworkDaemon
import CoworkTools
import CoworkTransport

public actor FakeBinaryConnection: BinaryConnecting {
  public let daemon: FakeBinaryDaemon
  public private(set) var starts = 0
  private var absences: Int
  private let exitStatus: Int32?
  private var greetings: [Greeting]
  public init(
    absences: Int = 0,
    greeting: Greeting = .serving(notes: [], resuming: []),
    exitStatus: Int32? = nil,
    greetings: [Greeting] = [],
  ) {
    self.exitStatus = exitStatus
    self.greetings = greetings
    self.absences = absences
    daemon = FakeBinaryDaemon(greeting: greeting)
  }

  public func open(_ hello: SessionHello) -> (any DaemonCalling)? {
    if absences > 0 {
      absences -= 1
      return nil
    }
    if !greetings.isEmpty {
      return FakeBinaryDaemon(greeting: greetings.removeFirst())
    }
    return daemon
  }

  public func start(_ hello: SessionHello) {
    starts += 1
  }

  public func startupStatus() -> Int32? {
    exitStatus
  }
}
