/// Turns a manual clock until something becomes true.
///
/// The daemon's retirement watch is a loop that sleeps, looks, and sleeps
/// again, so it only ever notices anything on a tick. Turning the dial once
/// would race the daemon's first sleep; turning it until the answer arrives
/// cannot, and still takes no real time.
///
/// **The dial is only turned while the daemon is ON it.** A tick spent while
/// the daemon is between sleeps wakes nobody, and on a machine busy enough that
/// the daemon does not get scheduled between turns, a whole budget of ticks can
/// go that way — leaving the test waiting on a departure that never comes.
/// Measured here on 2026-09-06, where it stalled the whole bundle.
public func turning(
  _ clock: ManualClock,
  by step: Duration = .seconds(60),
  ticks: Int = 500,
  until condition: @Sendable () async -> Bool,
) async -> Bool {
  for _ in 0 ..< ticks {
    if await condition() {
      return true
    }
    await waitingToBeWoken(on: clock)
    clock.advance(by: step)
    await Task.yield()
  }
  return await condition()
}

/// Waits for somebody to be waiting on the dial, so the next turn is a tick
/// that reaches them. Bounded: nothing waiting after this is nothing that will,
/// and the turn happens anyway rather than the test hanging on it.
private func waitingToBeWoken(on clock: ManualClock, tries: Int = 50) async {
  for _ in 0 ..< tries {
    if clock.sleeping > 0 {
      return
    }
    await Task.yield()
  }
}
