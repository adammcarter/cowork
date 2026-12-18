/// Turns `clock` by `step` each time something is asleep on it, for as long
/// as `fact` is still being waited on, and answers what `fact` answers.
///
/// Unlike `turning`, which looks at its condition between turns and gives up
/// after so many, nothing here is counted or polled: every turn waits for a
/// sleeper to be on the dial, and `fact` is a wait of its own that returns
/// when what it waits for changes, or false once the test is cancelled. On a
/// machine too busy to schedule the daemon between turns, a budget of turns
/// can run out; a wait cannot.
public func ticking(
  _ clock: ManualClock,
  by step: Duration,
  until fact: @escaping @Sendable () async -> Bool,
) async -> Bool {
  await withTaskGroup(of: Bool.self) { group in
    group.addTask {
      while !Task.isCancelled {
        await clock.parked(atLeast: 1)
        guard !Task.isCancelled else { break }
        clock.advance(by: step)
        await Task.yield()
      }
      return false
    }
    group.addTask {
      await fact()
    }
    // The turning only ends once cancelled, so the first answer is the fact's.
    let answer = await group.next() ?? false
    group.cancelAll()
    return answer
  }
}
