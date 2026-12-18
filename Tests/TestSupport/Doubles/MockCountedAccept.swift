import CoworkTransport

/// Another `SocketAccepting`, with every call to it counted as it begins.
///
/// A listener asks for its next connection only once it has finished with the
/// last: admitted it, refused it, or queued it. So the call after the one a
/// test is about is the moment that one's outcome can be read, and a test
/// waits for that call rather than polling the listener on the wall clock.
public struct MockCountedAccept: SocketAccepting {
  private let inner: any SocketAccepting
  private let calls = Tally()

  public init(over inner: any SocketAccepting) {
    self.inner = inner
  }

  public func accept(from descriptor: Int32) async -> SocketAcceptance {
    calls.add("accept")
    return await inner.accept(from: descriptor)
  }

  /// Calls made so far.
  public var count: Int {
    calls.count("accept")
  }

  /// Returns once `count` calls have begun, or once the waiting test is
  /// cancelled first; the caller checks `count` to tell which.
  public func begun(_ count: Int) async {
    await calls.reach("accept", count)
  }
}
