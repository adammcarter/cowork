import Darwin
import Synchronization

/// The processor time one piece of work costs, counted on the thread that runs
/// it, rather than the time that passes on the wall while it runs.
///
/// A test whose property is "this is cheap" — a megabyte refused unparsed, a
/// thousand rows validated, a sweep that is not quadratic — measured on the
/// wall also measures every other test sharing the cooperative pool, and on a
/// three-core runner that is most of what it measures. A thread's own
/// processor time counts only the instructions and system calls it made, so a
/// bound on it is a bound on the work, however busy the machine is.
public enum ThreadWork {
  /// Runs `body` here and answers what it returned and what it cost.
  public static func cost<T>(_ body: () throws -> T) rethrows -> (value: T, cost: Duration) {
    let started = now()
    let value = try body()
    return (value, now() - started)
  }

  /// Runs `body` on this thread through a hand-turned executor, so its work,
  /// and the work of every default actor it calls, is done here and counted;
  /// what it waits for elsewhere is not.
  public static func cost<T: Sendable>(
    _ body: @escaping @Sendable () async throws -> T,
  ) async throws -> (value: T, cost: Duration) {
    let executor = ManualTaskExecutor()
    let finished = Atomic(false)
    let task = Task(executorPreference: executor) {
      defer { finished.store(true, ordering: .sequentiallyConsistent) }
      return try await body()
    }
    var spent = Duration.zero
    while !Task.isCancelled {
      let seen = executor.queuedSoFar
      let before = now()
      executor.runUntilIdle()
      spent += now() - before
      if finished.load(ordering: .sequentiallyConsistent) {
        break
      }
      await executor.queued(beyond: seen)
    }
    return try await (task.value, spent)
  }

  private static func now() -> Duration {
    .nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID))
  }
}
