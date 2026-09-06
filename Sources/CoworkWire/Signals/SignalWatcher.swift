import Darwin
import Dispatch

/// `SignalWatching` on the real signal.
///
/// The disposition is set to ignore first and the delivery observed
/// separately, which is the only order that works: the default disposition for
/// a stop kills the process before any Swift runs, so a watch installed after
/// it would never see anything. Ignoring it does not lose the delivery — the
/// source still counts it — it only stops the kernel from acting first.
public struct SignalWatcher: SignalWatching {
  private let number: Int32

  public init(watching number: Int32 = SIGTERM) {
    self.number = number
  }

  public func stops() -> AsyncStream<Void> {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    source.setEventHandler { continuation.yield(()) }
    // The source is held by the stream rather than by this value: a struct
    // that has been copied and dropped must not take the watch with it, and a
    // source nobody retains stops delivering with no sign that it has.
    continuation.onTermination = { _ in source.cancel() }
    source.resume()
    return stream
  }
}
