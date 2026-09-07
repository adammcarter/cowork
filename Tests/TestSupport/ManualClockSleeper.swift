/// One cancellable sleeper on the manual clock.
struct ManualClockSleeper {
  let ticket: UInt64
  let until: Duration
  let waiter: CheckedContinuation<Void, any Error>
}
