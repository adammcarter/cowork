import CoworkTransport
import Darwin
import Synchronization

/// Two ends of one real connected socket, for the tests that must be run
/// against the kernel rather than against a fake.
///
/// `socketpair` rather than a bound address, because what these tests are about
/// is what happens ON a connection — short writes, a far end that vanishes, a
/// hang-up noticed — and none of that needs a path, a lock or a directory.
///
/// Nothing here blocks: both ends are non-blocking, and anything that has to
/// wait for the kernel waits on `Readiness` like the wire itself does.
public final class SocketPair: Sendable {
  /// The end a daemon would have been handed by `accept`.
  public let mine: Int32
  /// The end the session holds.
  public let theirs: Int32

  private let shut = Mutex<Set<Int32>>([])
  private let waiter = Waiter()

  public init() {
    var ends: [Int32] = [-1, -1]
    _ = socketpair(AF_UNIX, SOCK_STREAM, 0, &ends)
    mine = ends[0]
    theirs = ends[1]
    /// A far end that has gone is an ERROR THIS TEST READS, never a signal
    /// that takes the whole bundle down with it — which is what it did before
    /// this line existed, as `unexpected signal code 13`.
    for end in [mine, theirs] where end >= 0 {
      var on: Int32 = 1
      _ = setsockopt(end, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
      _ = fcntl(end, F_SETFL, fcntl(end, F_GETFL) | O_NONBLOCK)
    }
  }

  /// `mine`, held the way a daemon holds a connection it accepted: the
  /// channel owns it and closes it once let go, and this pair never does.
  ///
  /// A session outlives the pair that made it — it is still being served
  /// when a test's pair goes out of scope — and a pair that closed its end
  /// then freed a number the session still wrote to. Its `leaving` greeting
  /// at a stop landed in whatever the kernel handed that number to next:
  /// measured 2026-12-20 as an HTTP reply in another suite read as
  /// `{"leaving":…}`, and as a client that never saw its status line.
  public func daemonsEnd() -> DescriptorChannel {
    disown(mine)
    return DescriptorChannel(descriptor: mine, owning: true)
  }

  /// The session goes away.
  public func theyHangUp() {
    close(theirs)
  }

  /// This end now belongs to somebody else, who closes it. Said so that this
  /// pair does not close it a SECOND time when it goes: by then the number may
  /// have been handed out again, and closing it would shut somebody else's
  /// connection.
  public func disown(_ descriptor: Int32) {
    shut.withLock { _ = $0.insert(descriptor) }
  }

  /// Everything this end can read right now, without waiting for more.
  public func everythingWaiting(on descriptor: Int32, upTo bytes: Int = 1 << 20) -> [UInt8] {
    var buffer = [UInt8](repeating: 0, count: bytes)
    var got: [UInt8] = []
    while true {
      let read = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, bytes) }
      guard read > 0 else { break }
      got.append(contentsOf: buffer[..<read])
    }
    return got
  }

  /// Whether the OTHER end has been closed, as this end sees it.
  ///
  /// Asked of the far end rather than of the descriptor number, because a
  /// number that has been closed may since have been handed out again — and
  /// then "is it still open" answers yes about somebody else's connection.
  /// A read of zero bytes is the kernel saying the peer has gone, and nothing
  /// else says it.
  ///
  /// Waits on `Readiness` and nothing else, for as long as it takes: a wait
  /// the test's time limit ends by cancelling it, which answers false.
  public func sawTheirEnd(gone descriptor: Int32) async -> Bool {
    guard await Readiness.shared.readable(descriptor, as: waiter) == .ready else { return false }
    var byte: UInt8 = 0
    return Darwin.recv(descriptor, &byte, 1, MSG_PEEK) == 0
  }

  /// Whether the OTHER end is still there NOW, asked without waiting: a peek
  /// that finds nothing to read and no hang-up. A close is over by the time
  /// the call that closes returns, so asked straight after one, this is the
  /// answer and no amount of waiting would change it.
  public func theirEndIsStillOpen(_ descriptor: Int32) -> Bool {
    var byte: UInt8 = 0
    let peeked = Darwin.recv(descriptor, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
    return peeked > 0 || (peeked < 0 && (errno == EAGAIN || errno == EWOULDBLOCK))
  }

  /// Says something from the session's end, whole.
  public func theySay(_ bytes: [UInt8]) async {
    var from = 0
    while from < bytes.count {
      let written = bytes[from...]
        .withUnsafeBytes { Darwin.write(theirs, $0.baseAddress, $0.count) }
      if written > 0 {
        from += written
        continue
      }
      /// No room is a wait; an interrupted write is a retry; anything else is
      /// a far end that has gone, and the test reads that in what never arrives.
      guard written < 0 else { break }
      switch errno {
      case EAGAIN, EWOULDBLOCK:
        guard await Readiness.shared.writable(theirs, as: waiter) == .ready else { return }
      case EINTR:
        continue
      default:
        return
      }
    }
  }

  deinit {
    let already = shut.withLock { $0 }
    for descriptor in [mine, theirs] where descriptor >= 0 && !already.contains(descriptor) {
      Darwin.close(descriptor)
    }
  }

  private func close(_ descriptor: Int32) {
    let first = shut.withLock { descriptor >= 0 && $0.insert(descriptor).inserted }
    if first {
      Darwin.close(descriptor)
    }
  }
}
