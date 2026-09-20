import CoworkDaemon
import CoworkTransport
import Darwin
import Synchronization

/// A SESSION'S END of a real connection to a cowork's address.
///
/// The tests that must go through the kernel need something on the other side
/// of it, and it is deliberately not another `SocketSession`: a wire proved
/// against itself proves only that it agrees with itself.
///
/// Nothing here blocks: the descriptor is non-blocking, and every wait is a
/// suspension on `Readiness`, the same way the daemon under test waits.
public final class Caller: Sendable {
  public enum Refused: Error {
    case couldNotConnect(String)
  }

  public let descriptor: Int32
  private let gone = Mutex(false)
  private let waiter = Waiter()

  public init(connectingTo address: SocketAddress) throws {
    descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else {
      /// SAID BEFORE THROWING. A class whose init throws is still deinitialised,
      /// so a descriptor closed on the way out and closed again by `deinit` is
      /// closed TWICE — and the second one shuts whatever the number has since
      /// been handed out for. Measured here on 2026-09-06: the second close
      /// landed on a file another test was writing, which failed with EBADF.
      gone.withLock { $0 = true }
      throw Refused.couldNotConnect(address.path)
    }
    /// A daemon that has gone is an ERROR THIS TEST READS, never a signal that
    /// takes the whole bundle down with it.
    var on: Int32 = 1
    _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    var wanted = sockaddr_un()
    wanted.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &wanted.sun_path) { $0.copyBytes(from: Array(address.path.utf8)) }
    let joined = withUnsafePointer(to: &wanted) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard joined == 0 else {
      let reason = String(cString: strerror(errno))
      gone.withLock { $0 = true }
      Darwin.close(descriptor)
      throw Refused.couldNotConnect("\(address.path): \(reason)")
    }
    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
  }

  /// Connects as soon as somebody is serving there. A daemon takes its address
  /// on a task of its own, so a test that connects the instant it starts one is
  /// a test racing a bind.
  public static func waitingFor(_ address: SocketAddress, within seconds: Double = 5) async throws
    -> Caller
  {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < deadline {
      if let caller = try? Caller(connectingTo: address) {
        return caller
      }
      try? await Task.sleep(for: .milliseconds(5))
    }
    return try Caller(connectingTo: address)
  }

  /// Says something, whole.
  public func say(_ bytes: [UInt8]) async {
    var from = 0
    while from < bytes.count {
      let written = bytes[from...].withUnsafeBytes { Darwin.write(
        descriptor,
        $0.baseAddress,
        $0.count,
      ) }
      if written > 0 {
        from += written
        continue
      }
      /// No room is a wait; an interrupted write is a retry; anything else is
      /// a daemon that has gone, and the test reads that in what never comes back.
      guard written < 0 else { break }
      switch errno {
      case EAGAIN, EWOULDBLOCK:
        guard await Readiness.shared.writable(descriptor, as: waiter) == .ready else { return }
      case EINTR:
        continue
      default:
        return
      }
    }
  }

  /// Waits for one whole line and answers it, or nothing if none arrives.
  public func hears(within seconds: Double = 5) async -> String? {
    var frames = LineFrames()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    let room = buffer.count
    let deadline = ContinuousClock.now + .seconds(seconds)
    while true {
      let reading = descriptor
      let read = buffer.withUnsafeMutableBytes { Darwin.read(reading, $0.baseAddress, room) }
      if read > 0 {
        for framed in frames.take(buffer[..<read]) {
          guard case let .message(said) = framed else { continue }
          return said
        }
        continue
      }
      if read == 0 {
        return nil
      }
      guard errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR else { return nil }
      let remaining = deadline - ContinuousClock.now
      guard remaining > .zero else { return nil }
      let (descriptor, waiter) = (descriptor, waiter)
      let ready = await within(remaining) { await Readiness.shared.readable(descriptor, as: waiter)
      }
      guard ready == .ready else { return nil }
    }
  }

  /// What the daemon said, decoded — exactly as a session reads it before
  /// printing `plainWords` and exiting with `exitStatus`.
  public func hearsGreeting(within seconds: Double = 5) async -> Greeting? {
    guard let said = await hears(within: seconds) else { return nil }
    return try? WireCoder().decode(Greeting.self, from: said)
  }

  /// Everything waiting right now, without blocking for more.
  public func everythingWaiting(upTo bytes: Int = 1 << 20) -> [UInt8] {
    var buffer = [UInt8](repeating: 0, count: bytes)
    var got: [UInt8] = []
    while true {
      let reading = descriptor
      let read = buffer.withUnsafeMutableBytes { Darwin.read(reading, $0.baseAddress, bytes) }
      guard read > 0 else { break }
      got.append(contentsOf: buffer[..<read])
    }
    return got
  }

  public func hangUp() {
    let first = gone.withLock { gone -> Bool in
      guard !gone else { return false }
      gone = true
      return true
    }
    if first {
      Darwin.close(descriptor)
    }
  }

  deinit {
    hangUp()
  }
}
