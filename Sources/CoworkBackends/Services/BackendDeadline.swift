import CoworkContract

/// A bound is a race, with cancellation propagated to the losing operation.
enum BackendDeadline {
  static func run<Value: Sendable>(
    clock: any Clock<Duration>,
    within: Duration,
    operation: @escaping @Sendable () async throws
      -> Value,
  ) async throws -> Value {
    try await withThrowingTaskGroup(of: Value.self) { group in
      group.addTask { try await operation() }
      group.addTask {
        try await clock.sleep(for: within)
        throw BackendFailure.timeout
      }
      defer { group.cancelAll() }
      guard let value = try await group.next() else { throw BackendFailure.cancelled }
      return value
    }
  }
}
