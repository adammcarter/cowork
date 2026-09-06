/// Turns a manual clock until something becomes true.
///
/// The daemon's retirement watch is a loop that sleeps, looks, and sleeps
/// again, so it only ever notices anything on a tick. Turning the dial once
/// would race the daemon's first sleep; turning it until the answer arrives
/// cannot, and still takes no real time.
public func turning(
  _ clock: ManualClock, by step: Duration = .seconds(60), ticks: Int = 500,
  until condition: @Sendable () async -> Bool,
) async -> Bool {
  for _ in 0 ..< ticks {
    if await condition() {
      return true
    }
    await clock.advance(by: step)
    await Task.yield()
  }
  return await condition()
}
