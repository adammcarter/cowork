import CoworkDaemon
import CoworkTransport
import Darwin

/// Whole messages read off one end of a real connection, with no clock.
///
/// Framed by the same `LineFrames` the daemon uses, so what it reports is
/// what a real peer would have seen. It waits on `Readiness` alone: the
/// reading ends when enough lines have come, when the far end hangs up, or
/// when the test's time limit cancels it, never because a guessed interval ran
/// out first.
public struct WholeLines: Sendable {
  private let descriptor: Int32
  private let waiter = Waiter()

  public init(on descriptor: Int32) {
    self.descriptor = descriptor
    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
  }

  /// Whole messages until this many have arrived, or the far end has gone.
  public func lines(_ wanted: Int) async -> [String] {
    var frames = LineFrames()
    var said: [String] = []
    var buffer = [UInt8](repeating: 0, count: 256 * 1024)
    let room = buffer.count
    while said.count < wanted, !Task.isCancelled {
      let reading = descriptor
      let read = buffer.withUnsafeMutableBytes { Darwin.read(reading, $0.baseAddress, room) }
      if read > 0 {
        for framed in frames.take(buffer[..<read]) {
          guard case let .message(one) = framed else { continue }
          said.append(one)
        }
        continue
      }
      if read == 0 {
        break
      }
      guard errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR else { break }
      guard await Readiness.shared.readable(descriptor, as: waiter) == .ready else { break }
    }
    return said
  }
}
