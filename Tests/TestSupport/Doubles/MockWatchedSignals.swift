import CoworkTransport

/// A real `SignalWatching` that says when it has started watching.
///
/// A stop sent before the watch exists is one nobody counted, and the daemon
/// installs its watch from a task of its own. Waiting for the watch to be in
/// place lets a test send the real signal once, rather than resending it on the
/// wall clock until something notices.
public struct MockWatchedSignals: SignalWatching {
  private let watching: any SignalWatching
  /// "watching" moves once each time a watch has been installed.
  private let counts = Tally()

  public init(_ watching: any SignalWatching) {
    self.watching = watching
  }

  public func stops() async -> AsyncStream<Void> {
    let stream = await watching.stops()
    counts.add("watching")
    return stream
  }

  /// True once a watch is in place, or false if the waiting test is
  /// cancelled first.
  public func watched() async -> Bool {
    await counts.until("watching") { counts.count("watching") > 0 }
  }
}
