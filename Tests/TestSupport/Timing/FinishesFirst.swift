/// Whether `this` finishes before `that` does; whichever is still waiting is
/// then cancelled.
///
/// A test that a watch released nothing waits for the watch to sleep again,
/// but a defect that released the waiter may also stop the watch, and then it
/// never sleeps again. Racing the answer against the next sleep ends the wait
/// either way, so the proof fails rather than hangs.
/// Both sides must end when cancelled — `until` and `parked(atLeast:)` do; a
/// bare `task.value` does not, and would hold this open until the task ends.
public func finishesFirst(
  _ this: @escaping @Sendable () async -> Void,
  before that: @escaping @Sendable () async -> Void,
) async -> Bool {
  await withTaskGroup(of: Bool.self) { group in
    group.addTask {
      await this()
      return true
    }
    group.addTask {
      await that()
      return false
    }
    let first = await group.next() ?? false
    group.cancelAll()
    return first
  }
}
