import CoworkDaemon
import CoworkTransport

/// `SignalWatching` with no signal: a stop is delivered at the exact moment the
/// test chooses, and never at any other.
///
/// A stop delivered before anything is watching is REMEMBERED rather than lost.
/// The daemon subscribes from inside a task it has just started, so a test that
/// stopped it "immediately" would otherwise be racing the daemon's own
/// start-up and passing or failing on the outcome.
public actor MockHandSignals: SignalWatching {
  private var watchers: [AsyncStream<Void>.Continuation] = []
  private var delivered = 0

  public init() {}

  public func stops() -> AsyncStream<Void> {
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    for _ in 0 ..< delivered {
      continuation.yield(())
    }
    watchers.append(continuation)
    return stream
  }

  /// Deliver a stop, now.
  public func deliverStop() {
    delivered += 1
    for watcher in watchers {
      watcher.yield(())
    }
  }
}
