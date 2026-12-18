import CoworkWorkers

/// Stop publishes the induced exit, then stays suspended until the test releases it.
public actor MockCompetingStopHandle: ProcessHandle, Changing {
  public nonisolated let changes = Tally()
  public nonisolated let pid: Int32 = 123
  public nonisolated let events: AsyncStream<ProcessEvent>
  public private(set) var stopping = false {
    didSet { changes.add("changed") }
  }

  private let saying: AsyncStream<ProcessEvent>.Continuation
  private let ending: ProcessEvent
  private var held: CheckedContinuation<Void, Never>?

  public init(ending: ProcessEvent) {
    (events, saying) = AsyncStream.makeStream()
    self.ending = ending
  }

  public func stop(gracePeriod _: Duration) async {
    stopping = true
    saying.yield(ending)
    saying.finish()
    await withCheckedContinuation { held = $0 }
  }

  public func release() {
    held?.resume()
    held = nil
  }
}
