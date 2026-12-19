import CoworkTransport

/// The kernel's exit observation, held between seeing the exit and handing it
/// over: the order in which a loaded machine can run the two.
///
/// It sees the exit through the table it wraps, then keeps it until the test
/// lets go or the watching task is cancelled, so a test can put whatever it
/// likes between "the process is gone" and "the launch has been told".
public final class MockHeldExitObserver: ProcessObserving {
  private let seeing: any ProcessObserving
  private let counts = Tally()

  public init(_ seeing: any ProcessObserving) {
    self.seeing = seeing
  }

  public func exit(of pid: Int32, as waiter: Waiter) async -> Ready {
    let ready = await seeing.exit(of: pid, as: waiter)
    counts.add("seen")
    await counts.reach("released", 1)
    counts.add("handed")
    return ready
  }

  /// Returns once the exit has been seen and is being held.
  public func seen() async {
    await counts.reach("seen", 1)
  }

  /// Returns once the held exit has been handed over, by a release or by the
  /// watching task's cancellation.
  public func handed() async {
    await counts.reach("handed", 1)
  }

  /// Lets the held exit go.
  public func release() {
    counts.add("released")
  }
}
