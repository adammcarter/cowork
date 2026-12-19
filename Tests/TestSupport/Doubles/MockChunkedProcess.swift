import CoworkWorkers

/// A deterministic process stream, including arbitrary byte boundaries.
public struct MockChunkedProcess: ProcessSpawning, ProcessHandle {
  public let pid: Int32 = 4567
  public let events: AsyncStream<ProcessEvent>

  public init(_ events: [ProcessEvent]) {
    self.events = AsyncStream { continuation in
      for event in events {
        continuation.yield(event)
      }
      continuation.finish()
    }
  }

  public func spawn(_ spec: ProcessSpec) async throws(SpawnFailure) -> any ProcessHandle {
    self
  }

  public func stop(gracePeriod: Duration) async {}
}
