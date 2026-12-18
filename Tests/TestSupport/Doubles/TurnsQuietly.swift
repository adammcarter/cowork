/// Turns `clock` by `step`, `laps` times, each turn only once `count` are
/// parked on it, then waits for those `count` to park again; answers true if
/// all of that finished before `fact` did.
///
/// A proof that something does NOT happen turns the dial to the point where it
/// would have, and looks once whatever sleeps on the dial has woken, looked,
/// and gone back to sleep: nothing counted, nothing polled. A defect that does
/// the thing may also stop the loop, which then never parks again, so `fact`
/// is raced against it and the proof fails rather than hangs.
public func turnsQuietly(
  _ clock: ManualClock,
  by step: Duration,
  laps: Int = 1,
  parked count: Int,
  unless fact: @escaping @Sendable () async -> Bool,
) async -> Bool {
  await finishesFirst {
    for _ in 0 ..< laps {
      await clock.advance(by: step, onceParked: count)
    }
    await clock.parked(atLeast: count)
  } before: {
    _ = await fact()
  }
}
