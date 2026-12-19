import CoworkTransport

/// All stop callers join one cancellation-independent drain.
actor Stopping {
  private var task: Task<Departure, Never>?

  func run(_ operation: @escaping @Sendable () async -> Departure) async -> Departure {
    if let task {
      return await task.value
    }
    let task = Task { await operation() }
    self.task = task
    return await task.value
  }

  func joined() async -> Departure? {
    await task?.value
  }
}
