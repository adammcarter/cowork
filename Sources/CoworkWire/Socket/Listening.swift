/// THE WAY IN, as the kernel gives it: a bound address that hands back
/// connected channels.
///
/// The one seam the socket syscalls are behind, so everything above it — who is
/// admitted, what is said, when the way in is let go — is provable without a
/// socket, and the socket itself is proved by running the same contract against
/// this and against the fake.
public protocol Listening: Sendable {
  /// Fatal acceptance failure, set before the connections stream finishes.
  var refusal: SocketRefusal? { get async }
  /// Counted nonfatal admission refusals, available while acceptance continues.
  var connectionRefusal: SocketRefusal? { get async }
  /// Take the address, clearing anything a daemon that died left there.
  ///
  /// **ONLY EVER WHILE HOLDING THE LOCK.** A socket file is not a lock: an
  /// abandoned one looks exactly like a live one, and the version that guesses
  /// sometimes unlinks a serving daemon's socket. Holding the lock is the proof
  /// that nobody is serving through it, which makes the file litter.
  func take(_ address: SocketAddress) async throws(SocketRefusal)
  /// Connections as they arrive. Finishes once the way in has been let go.
  func connections() async -> AsyncStream<any ByteChannel>
  /// Let go of the way in, so a successor can take it NOW rather than when this
  /// daemon's longest worker finishes. Nothing already attached is disturbed.
  func letGo() async
}

public extension Listening {
  var connectionRefusal: SocketRefusal? {
    nil
  }

  var refusal: SocketRefusal? {
    nil
  }
}
