import CoworkFiles
import Darwin
import Foundation

/// `Listening` on a real unix domain socket.
///
/// The whole of the kernel is behind this one type: bind, listen, accept and
/// the descriptor each connection arrives on. Everything else in the wire is a
/// value or a protocol, which is what lets the rest be proved without one.
///
/// An actor, and no thread of its own: the listener is non-blocking, and a
/// task waits on `Readiness` for the next connection to arrive.
public actor UnixListener: Listening {
  private let readiness: Readiness
  private let clock: any Clock<Duration>
  private let calls: any SocketAccepting
  private let peers: any PeerIdentifying
  private let admissionLimit: Int
  public private(set) var pendingAdmissionCount = 0
  public private(set) var refusedConnectionCount = 0
  public private(set) var connectionRefusal: SocketRefusal?
  public private(set) var refusal: SocketRefusal?
  private let waiter = Waiter()
  private var descriptor: Int32?
  private var path: String?
  private var accepting: Task<Void, Never>?
  private var arriving: AsyncStream<any ByteChannel>.Continuation?
  private var letGone = false
  private var acceptorStopped = true
  private var stopWaiters: [CheckedContinuation<Void, Never>] = []

  public init(
    readiness: Readiness = .shared,
    clock: any Clock<Duration> = ContinuousClock(),
    accepting: any SocketAccepting = KernelAccept(),
    identifying peers: any PeerIdentifying = KernelPeerIdentity(),
    admissionLimit: Int = 256,
  ) {
    self.admissionLimit = max(0, admissionLimit)
    self.readiness = readiness
    self.clock = clock
    calls = accepting
    self.peers = peers
  }

  public func take(_ address: SocketAddress) throws(SocketRefusal) {
    try establish(address.directory)
    /// **CLEARED FIRST.** A socket file left by a daemon that died looks
    /// exactly like a live one, so this is safe only because whoever gets here
    /// holds the lock — which is the proof that nobody is serving through it.
    unlink(address.path)

    let listener = socket(AF_UNIX, SOCK_STREAM, 0)
    guard listener >= 0 else {
      throw .couldNotTakeTheAddress(address.path, reason: String(cString: strerror(errno)))
    }
    _ = fcntl(listener, F_SETFL, fcntl(listener, F_GETFL) | O_NONBLOCK)
    var wanted = sockaddr_un()
    wanted.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &wanted.sun_path) { $0.copyBytes(from: Array(address.path.utf8)) }

    let bound = withUnsafePointer(to: &wanted) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard bound == 0, listen(listener, 64) == 0 else {
      let reason = String(cString: strerror(errno))
      close(listener)
      throw .couldNotTakeTheAddress(address.path, reason: reason)
    }
    /// **THE DIRECTORY IS WHAT PROTECTS THIS, and the mode is belt and
    /// braces.** The build this replaces narrowed `umask` around the bind so
    /// the socket was never briefly world-reachable — but `umask` is a property
    /// of the PROCESS, not of this call, and every other thread creating a
    /// directory during that window gets one with no execute bit and nobody can
    /// reach what is inside it. Measured here on 2026-09-06 across concurrent
    /// suites. The run directory is already 0700, which makes the socket
    /// unreachable by anybody else whatever its own mode is, so the window the
    /// `umask` was buying was not worth what it cost.
    do {
      guard chmod(address.path, 0o600) == 0 else { throw POSIXError(.EPERM) }
      try FilePermissions.stripACL(at: address.path)
    } catch {
      close(listener)
      unlink(address.path)
      throw .couldNotTakeTheAddress(address.path, reason: "permissions: \(error)")
    }

    if let previous = descriptor {
      close(previous)
    }
    descriptor = listener
    path = address.path
  }

  public func connections() -> AsyncStream<any ByteChannel> {
    let (stream, continuation) = AsyncStream<any ByteChannel>.makeStream(
      bufferingPolicy: .bufferingOldest(admissionLimit),
    )
    guard !letGone, let listener = descriptor, accepting == nil else {
      continuation.finish()
      return stream
    }
    arriving = continuation
    acceptorStopped = false
    accepting = Task {
      if let code = await accept(listener, into: continuation) {
        refusal = .couldNotAccept(reason: String(cString: strerror(code)))
      }
      continuation.finish()
      self.acceptorLeft()
    }
    return stream
  }

  /// The address goes with it, so a successor takes it NOW rather than when
  /// this daemon's longest worker finishes. Nothing already attached is
  /// disturbed: accepted connections are their own channels.
  public func letGo() async {
    guard !letGone else { return }
    letGone = true
    let listener = descriptor
    descriptor = nil
    accepting?.cancel()
    await readiness.forget(waiter)
    await acceptorToLeave()
    await readiness.release(waiter)
    arriving?.finish()
    arriving = nil
    if let listener {
      close(listener)
    }
    if let taken = path {
      unlink(taken)
    }
    path = nil
  }

  /// The run directory: made if it is not there, and refused BY NAME if it is
  /// there and open to anybody else. Everything that crosses this socket is one
  /// user's environment and one user's work.
  private func establish(_ directory: String) throws(SocketRefusal) {
    var status = stat()
    if lstat(directory, &status) == 0 {
      guard status.st_mode & S_IFMT == S_IFDIR, status.st_uid == geteuid(),
            status.st_mode & 0o077 == 0
      else {
        throw .theDirectoryIsNotOurs(directory, mode: UInt16(status.st_mode & 0o777))
      }
    }
    do {
      try FilePermissions.createDirectories(at: URL(filePath: directory))
      let descriptor = open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
      guard descriptor >= 0 else { throw POSIXError(.EPERM) }
      defer { close(descriptor) }
      guard fchmod(descriptor, 0o700) == 0 else { throw POSIXError(.EPERM) }
      try FilePermissions.stripACL(descriptor)
    } catch {
      throw .couldNotMakeTheDirectory(directory, reason: "\(error)")
    }
  }

  private func acceptorToLeave() async {
    guard !acceptorStopped else { return }
    await withCheckedContinuation { stopWaiters.append($0) }
  }

  private func acceptorLeft() {
    acceptorStopped = true
    let waiting = stopWaiters
    stopWaiters = []
    for continuation in waiting {
      continuation.resume()
    }
  }

  private func admit(_ descriptor: Int32) -> Bool {
    let reason: String
    do {
      let uid = try peers.uid(of: descriptor)
      if uid == geteuid() {
        return true
      }
      reason = "peer uid \(uid) is not daemon uid \(geteuid())"
    } catch {
      let code = (error as? POSIXError)?.code.rawValue ?? EIO
      reason = "peer credentials failed with errno \(code)"
    }
    close(descriptor)
    refusedConnectionCount += 1
    connectionRefusal = .connectionRefused(reason: reason, count: refusedConnectionCount)
    return false
  }

  private func admitted() {
    pendingAdmissionCount -= 1
  }

  private func enqueue(
    _ arrived: Int32,
    into continuation: AsyncStream<any ByteChannel>.Continuation,
  ) async {
    guard pendingAdmissionCount < admissionLimit else {
      close(arrived)
      refusedConnectionCount += 1
      connectionRefusal = .theAdmissionQueueIsFull(
        limit: admissionLimit, count: refusedConnectionCount,
      )
      return
    }
    pendingAdmissionCount += 1
    let channel = DescriptorChannel(
      descriptor: arrived,
      owning: true,
      readiness: readiness,
      admissionComplete: { await self.admitted() },
    )
    switch continuation.yield(channel) {
    case .enqueued:
      break
    case .dropped, .terminated:
      await channel.letGo()
    @unknown default:
      await channel.letGo()
    }
  }

  /// Connections as the kernel hands them over, until the way in is let go.
  private func accept(
    _ listener: Int32,
    into continuation: AsyncStream<any ByteChannel>.Continuation,
  ) async -> Int32? {
    while !Task.isCancelled {
      let result = await calls.accept(from: listener)
      if case let .accepted(arrived) = result {
        guard admit(arrived) else { continue }
        /// OWNED: a daemon closes the connections it accepted, or it runs out
        /// of descriptors after a few hundred sessions.
        await enqueue(arrived, into: continuation)
        continue
      }
      guard case let .failed(code) = result else { continue }
      switch code {
      case EINTR:
        continue
      case EMFILE, ENFILE, ENOMEM, ENOBUFS:
        do { try await clock.sleep(for: .milliseconds(50)) } catch { return nil }
      case EAGAIN, EWOULDBLOCK:
        guard await readiness.readable(listener, as: waiter) == .ready else {
          return Task.isCancelled ? nil : EBADF
        }
      default:
        return code
      }
    }
    return nil
  }
}
