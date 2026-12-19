/// One wait on a `Tally`: resumed once `key` reaches `target`.
struct TallyWaiter {
  let ticket: UInt64
  let key: String
  let target: Int
  let waiter: CheckedContinuation<Void, Never>
}
