import Darwin

/// `ByteChannel` on a connected descriptor: the one place cowork reads or
/// writes a socket.
///
/// An actor, and no thread of its own: the descriptor is non-blocking, a read
/// or write that cannot proceed is a SUSPENSION on `Readiness`, and the reader
/// is a task that costs nothing while it waits. Seven idle sessions are seven
/// descriptors and nothing else.
public actor DescriptorChannel: ByteChannel {
  private let descriptor: Int32
  /// Whether this channel closes the descriptor when it is let go. A daemon
  /// owns the sockets it accepted; a caller handing one in keeps it. STATED
  /// when the channel is made rather than guessed from how it is used.
  private let owned: Bool
  private let readiness: Readiness
  private let waiter = Waiter()
  /// WHICH socket this is, not just which number: the number is closed and
  /// handed to the next connection, and a reader woken a moment before its
  /// owner closed under it would otherwise read the new owner's bytes.
  /// Measured 2026-09-07. Checked after every wake, before every read.
  private let identity: SocketIdentity
  private var reading: Task<Void, Never>?
  private var arriving: AsyncStream<[UInt8]>.Continuation?
  private var letGone = false
  private var releasing: Task<Void, Never>?
  /// True until a reader starts, and again once it has left the descriptor.
  private var readerStopped = true
  private var stopWaiters: [CheckedContinuation<Void, Never>] = []

  public init(descriptor: Int32, owning owned: Bool = false, readiness: Readiness = .shared) {
    self.descriptor = descriptor
    self.owned = owned
    self.readiness = readiness
    identity = SocketIdentity(of: descriptor)
    let flags = fcntl(descriptor, F_GETFL)
    if flags >= 0 {
      _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
    }
    /// A connection whose far end has gone must be an ERROR THIS CHANNEL
    /// REPORTS, never a signal that kills a daemon serving six other sessions.
    var on: Int32 = 1
    _ = setsockopt(
      descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size),
    )
  }

  /// Whether nothing of this channel is still reading its descriptor.
  var readerHasStopped: Bool {
    readerStopped
  }

  public func bytes() -> AsyncStream<[UInt8]> {
    let (stream, continuation) = AsyncStream<[UInt8]>.makeStream()
    guard !letGone, reading == nil else {
      continuation.finish()
      return stream
    }
    arriving = continuation
    readerStopped = false
    reading = Task { [descriptor, readiness, waiter] in
      await Self.read(descriptor, identity, waitingOn: readiness, as: waiter, into: continuation)
      self.readerLeft()
    }
    return stream
  }

  public func push(_ bytes: ArraySlice<UInt8>) throws(WireFault) -> Int {
    guard !letGone else { throw .theWireHasBeenLetGo }
    let written = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
    guard written < 0 else { return written }
    switch errno {
    /// No room and an interrupted write are both a WAIT AND A RETRY: zero
    /// bytes taken, no fault, nothing lost.
    case EAGAIN, EWOULDBLOCK, EINTR:
      return 0
    case EPIPE, ECONNRESET, ENOTCONN, ESHUTDOWN, EBADF:
      throw .theFarEndHasGone
    default:
      throw .theKernelRefused(String(cString: strerror(errno)))
    }
  }

  public func waitForRoom() async {
    guard !letGone else { return }
    _ = await readiness.writable(descriptor, as: waiter)
  }

  /// WOKEN, WAITED FOR, AND ONLY THEN CLOSED. A closed number is handed to the
  /// very next connection, and a reader still on it would take that
  /// connection's first bytes — measured 2026-09-06 as a hello that arrived
  /// short. Forgetting the waiter ends the reader's wait whether it has begun
  /// or not, and `shutdown` ends a read in flight; the close comes after both.
  public func letGo() async {
    if let releasing {
      await releasing.value
      return
    }
    letGone = true
    let release = Task { await finishRelease() }
    releasing = release
    await release.value
  }

  /// Every caller joins this one completion, including calls arriving while
  /// readiness or the reader is suspended. The owned descriptor closes once.
  private func finishRelease() async {
    if owned {
      _ = shutdown(descriptor, SHUT_RDWR)
    }
    await readiness.forget(waiter)
    await readerToLeave()
    await readiness.release(waiter)
    arriving?.finish()
    arriving = nil
    /// Closed ONCE, and only when it was ours: a second close hands back a
    /// number that may since have been given out again, and shuts somebody
    /// else's connection.
    if owned {
      close(descriptor)
    }
  }

  /// Suspends until the reader has left the descriptor; returns at once if
  /// there never was one, or it has already gone.
  private func readerToLeave() async {
    guard !readerStopped else { return }
    await withCheckedContinuation { stopWaiters.append($0) }
  }

  /// Called by the reader on its way out, and nowhere else.
  private func readerLeft() {
    readerStopped = true
    let waiting = stopWaiters
    stopWaiters = []
    for continuation in waiting {
      continuation.resume()
    }
  }

  /// Complete arrivals, in whatever sizes the kernel gives them, until the far
  /// end hangs up or this channel is let go.
  private static func read(
    _ descriptor: Int32,
    _ identity: SocketIdentity,
    waitingOn readiness: Readiness,
    as waiter: Waiter,
    into continuation: AsyncStream<[UInt8]>.Continuation,
  ) async {
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    let room = buffer.count
    while true {
      /// Still ours? A descriptor closed under us reads as somebody else's
      /// socket or as nothing, and either way this reader is finished.
      guard identity.still(describes: descriptor) else { break }
      let read = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, room) }
      if read == 0 {
        break // the session hung up
      }
      if read > 0 {
        continuation.yield(Array(buffer[..<read]))
        continue
      }
      guard errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR else { break }
      guard await readiness.readable(descriptor, as: waiter) == .ready else { break }
    }
    continuation.finish()
  }
}
