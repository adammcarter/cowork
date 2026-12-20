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
  private let inboundBudget: Int
  private let watcher: (any CountWatching)?
  private var queued: [[UInt8]] = []
  public private(set) var queuedByteCount = 0 {
    didSet {
      watcher?.counted(Self.queuedKey, is: queuedByteCount)
    }
  }

  public private(set) var peakQueuedByteCount = 0
  private var capacity: CheckedContinuation<Void, Never>? {
    didSet {
      watcher?.counted(Self.pausedKey, is: capacity == nil ? 0 : 1)
    }
  }

  private var consumer: CheckedContinuation<[UInt8]?, Never>?
  private var ended = false
  private var admission: (@Sendable () async -> Void)?
  private var letGone = false
  private var releasing: Task<Void, Never>?
  /// True until a reader starts, and again once it has left the descriptor.
  private var readerStopped = true
  private var stopWaiters: [CheckedContinuation<Void, Never>] = []

  /// What `queuedByteCount` is told to as it moves.
  package static let queuedKey = "channel.queued"
  /// One while the reader is paused at the high water mark, zero otherwise.
  package static let pausedKey = "channel.pausedForCapacity"

  public init(
    descriptor: Int32,
    owning owned: Bool = false,
    readiness: Readiness = .shared,
    inboundBudget: Int = 1024 * 1024,
    admissionComplete: (@Sendable () async -> Void)? = nil,
  ) {
    self.init(
      descriptor: descriptor,
      owning: owned,
      readiness: readiness,
      inboundBudget: inboundBudget,
      admissionComplete: admissionComplete,
      watcher: nil,
    )
  }

  /// A channel whose count of queued inbound bytes is told to `watcher` as it
  /// moves.
  package init(
    descriptor: Int32,
    inboundBudget: Int,
    watching watcher: any CountWatching,
  ) {
    self.init(
      descriptor: descriptor,
      owning: false,
      readiness: .shared,
      inboundBudget: inboundBudget,
      admissionComplete: nil,
      watcher: watcher,
    )
  }

  private init(
    descriptor: Int32,
    owning owned: Bool,
    readiness: Readiness,
    inboundBudget: Int,
    admissionComplete: (@Sendable () async -> Void)?,
    watcher: (any CountWatching)?,
  ) {
    self.watcher = watcher
    self.inboundBudget = max(1, inboundBudget)
    admission = admissionComplete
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
    guard !letGone, reading == nil else { return AsyncStream { $0.finish() } }
    readerStopped = false
    reading = Task {
      await read()
      endInput()
      readerLeft()
    }
    return AsyncStream(unfolding: { await self.nextBytes() }, onCancel: {
      Task { await self.letGo() }
    })
  }

  public func admissionComplete() async {
    let release = admission
    admission = nil
    await release?()
  }

  private func nextBytes() async -> [UInt8]? {
    if !queued.isEmpty {
      let bytes = queued.removeFirst()
      queuedByteCount -= bytes.count
      if queuedByteCount <= inboundBudget / 2 {
        capacity?.resume()
        capacity = nil
      }
      return bytes
    }
    guard !ended else { return nil }
    return await withCheckedContinuation { consumer = $0 }
  }

  private func endInput() {
    ended = true
    consumer?.resume(returning: nil)
    consumer = nil
    capacity?.resume()
    capacity = nil
  }

  private func deliver(_ bytes: [UInt8]) {
    if let consumer {
      self.consumer = nil
      consumer.resume(returning: bytes)
    } else {
      queued.append(bytes)
      queuedByteCount += bytes.count
      peakQueuedByteCount = max(peakQueuedByteCount, queuedByteCount)
    }
  }

  public func push(_ bytes: ArraySlice<UInt8>) throws(WireFault) -> Int {
    guard !letGone else { throw .theWireHasBeenLetGo }
    /// Checked before every write as before every read. A handed-in descriptor
    /// its caller has closed is a number the kernel hands out again, and a
    /// write by number lands in whatever connection now holds it — measured
    /// 2026-12-20 as a daemon's `leaving` greeting read by an HTTP client.
    guard identity.still(describes: descriptor) else { throw .theFarEndHasGone }
    let writing = descriptor
    let written = bytes.withUnsafeBytes { Darwin.write(writing, $0.baseAddress, $0.count) }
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
    guard !letGone, identity.still(describes: descriptor) else { return }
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
    endInput()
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
    await admissionComplete()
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
  private func read() async {
    var buffer = [UInt8](repeating: 0, count: min(64 * 1024, inboundBudget))
    while !letGone {
      if queuedByteCount == inboundBudget {
        await withCheckedContinuation { capacity = $0 }
        guard !letGone else { break }
        guard await readiness.readable(descriptor, as: waiter) == .ready else { break }
      }
      guard !letGone, identity.still(describes: descriptor) else { break }
      let room = min(buffer.count, inboundBudget - queuedByteCount)
      let reading = descriptor
      let count = buffer.withUnsafeMutableBytes { Darwin.read(reading, $0.baseAddress, room) }
      if count == 0 {
        break
      }
      if count > 0 {
        deliver(Array(buffer[..<count]))
        continue
      }
      guard errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR else { break }
      guard await readiness.readable(descriptor, as: waiter) == .ready else { break }
    }
  }
}
