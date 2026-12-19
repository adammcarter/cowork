import CoworkWorkers

/// `ProcessSpawning` for a JSON-RPC model lister: every spawn is recorded and
/// answered by a `MockRPCProcess` holding the conversation it was launched with.
public actor MockRPCSpawner: ProcessSpawning, Changing {
  public nonisolated let changes = Tally()
  public private(set) var specs: [ProcessSpec] = [] {
    didSet { changes.add("changed") }
  }

  public private(set) var processes: [MockRPCProcess] = [] {
    didSet { changes.add("changed") }
  }

  private let handshake: MockRPCProcess.Handshake

  public init(handshake: MockRPCProcess.Handshake = .accepts) {
    self.handshake = handshake
  }

  public func spawn(_ spec: ProcessSpec) -> any ProcessHandle {
    specs.append(spec)
    let process = MockRPCProcess(stdin: spec.stdin, handshake: handshake)
    processes.append(process)
    return process
  }
}
