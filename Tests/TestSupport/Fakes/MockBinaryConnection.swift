import CoworkCLI
import CoworkDaemon
import CoworkTools
import CoworkTransport

public actor MockBinaryConnection: BinaryConnecting, Changing {
  public nonisolated let changes = Tally()
  public let daemon: MockBinaryDaemon
  public private(set) var starts = 0 {
    didSet { changes.add("changed") }
  }

  /// How many times the daemon this connection started was stopped again.
  public private(set) var stoppedStarts = 0
  private var absences: Int
  private let exitStatus: Int32?
  private var greetings: [Greeting]
  private var holdsStart: Bool
  private var held: [CheckedContinuation<Void, Never>] = []
  public init(
    absences: Int = 0,
    greeting: Greeting = .serving(notes: [], resuming: []),
    exitStatus: Int32? = nil,
    greetings: [Greeting] = [],
    holdingStart: Bool = false,
  ) {
    self.exitStatus = exitStatus
    self.greetings = greetings
    self.absences = absences
    holdsStart = holdingStart
    daemon = MockBinaryDaemon(greeting: greeting)
  }

  public func open(_ hello: SessionHello) -> (any DaemonLink)? {
    if absences > 0 {
      absences -= 1
      return nil
    }
    if !greetings.isEmpty {
      return MockBinaryDaemon(greeting: greetings.removeFirst())
    }
    return daemon
  }

  /// Counts the start, then, when holding, waits for `releaseStart()`.
  public func start(_ hello: SessionHello) async {
    starts += 1
    if holdsStart {
      await withCheckedContinuation { held.append($0) }
    }
  }

  /// Lets a held start return.
  public func releaseStart() {
    holdsStart = false
    let waiting = held
    held.removeAll()
    for continuation in waiting {
      continuation.resume()
    }
  }

  public func startupStatus() -> Int32? {
    exitStatus
  }

  public func stopStarted() {
    stoppedStarts += 1
  }
}
