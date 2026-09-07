/// One acquired dispatch lock. Release after the complete disk transaction.
protocol DispatchLockHolding: Sendable {
  func release()
}
