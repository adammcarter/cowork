import Synchronization

/// A task executor turned by hand, as `ManualClock` is a clock turned by hand.
///
/// A task started with this as its preference queues its work here and runs
/// only when the test says, on the test's own thread. `runUntilIdle()` runs it
/// to its first real suspension and comes back; a call in it that blocks its
/// thread instead of suspending never comes back, and holds the test's thread
/// with it. That makes "it suspends" and "it blocks" two different, repeatable
/// outcomes rather than a race across a pool as wide as the machine.
/// A default actor's work runs here too, for a task that prefers this
/// executor; an actor with an executor of its own runs there.
public final class ManualTaskExecutor: TaskExecutor, Sendable {
  private let queued = Mutex<[UnownedJob]>([])
  private let arrivals = Tally()

  public init() {}

  public func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    queued.withLock { $0.append(job) }
    arrivals.add("queued")
  }

  /// Runs every queued job, and every job those queue, until none is left.
  public func runUntilIdle() {
    let executor = asUnownedTaskExecutor()
    while let job = next() {
      job.runSynchronously(on: executor)
    }
  }

  /// How many jobs have been queued here so far.
  public var queuedSoFar: Int {
    arrivals.count("queued")
  }

  /// Returns once more than `count` jobs have been queued here, or once this
  /// task is cancelled.
  public func queued(beyond count: Int) async {
    await arrivals.reach("queued", count + 1)
  }

  /// Runs jobs as they are queued, until this task is cancelled: for the part
  /// of a test after the turn it means to inspect.
  public func serve() async {
    while !Task.isCancelled {
      let seen = arrivals.count("queued")
      runUntilIdle()
      await arrivals.reach("queued", seen + 1)
    }
  }

  private func next() -> UnownedJob? {
    queued.withLock { $0.isEmpty ? nil : $0.removeFirst() }
  }
}
