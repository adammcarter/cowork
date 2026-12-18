/// Nobody is told what the daemon holds: the daemon's own default.
public struct UnobservedHolding: HeldObserving {
  public init() {}

  public func held(_: Int) {}
}
