import CoworkWorkers

/// A real process spawner that exposes delivery state to tests.
public actor MockRecordingSpawner: ProcessSpawning {
  private let spawner: any ProcessSpawning
  public private(set) var processes: [any ProcessHandle] = []

  public init(spawner: any ProcessSpawning = ProcessSpawner()) {
    self.spawner = spawner
  }

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    let process = try await spawner.spawn(spec)
    processes.append(process)
    return process
  }

  public func taskWasTaken() async -> Bool {
    guard let process = processes.last else { return false }
    return await process.taskWasTaken()
  }
}
