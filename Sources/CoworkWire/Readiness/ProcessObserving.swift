/// Observes an existing process without spawning or waiting on a worker thread.
public protocol ProcessObserving: Sendable {
  func exit(of pid: Int32, as waiter: Waiter) async -> Ready
}
