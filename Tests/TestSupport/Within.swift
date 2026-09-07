/// The answer, or nothing if it took longer than this. The loser is cancelled,
/// so a wait on `Readiness` that lost is ended rather than left parked.
public func within<T: Sendable>(
  _ limit: Duration, _ body: @escaping @Sendable () async -> T,
) async -> T? {
  await withTaskGroup(of: T?.self) { group in
    group.addTask { await body() }
    group.addTask {
      try? await Task.sleep(for: limit)
      return nil
    }
    var first: T?
    if let finished = await group.next() {
      first = finished
    }
    group.cancelAll()
    return first
  }
}
