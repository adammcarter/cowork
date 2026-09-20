import CoworkDaemon
import CoworkTransport
import Darwin

/// WHOLE MESSAGES read off one end of a real connection.
///
/// The stress rows are about what survives the kernel — a reply far larger than
/// any socket buffer, many senders at once — and none of that is observable
/// from what a fake was handed. This reads the far end the way a session does:
/// bytes as they arrive, framed into lines by the same `LineFrames` the daemon
/// uses, so what it reports is what a real peer would have seen.
public struct Overheard: Sendable {
  private let descriptor: Int32
  private let waiter = Waiter()

  public init(on descriptor: Int32) {
    self.descriptor = descriptor
    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
  }

  /// Whole messages until this many have arrived, or the wait runs out.
  /// Answers what it has either way, so a test says what was missing rather
  /// than hanging until somebody kills it.
  public func lines(_ wanted: Int, within seconds: Double = 60) async -> [String] {
    var frames = LineFrames()
    var said: [String] = []
    var buffer = [UInt8](repeating: 0, count: 256 * 1024)
    let room = buffer.count
    let deadline = ContinuousClock.now + .seconds(seconds)
    while said.count < wanted {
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
      let remaining = deadline - ContinuousClock.now
      guard remaining > .zero else { break }
      let (descriptor, waiter) = (descriptor, waiter)
      let ready = await within(remaining) { await Readiness.shared.readable(descriptor, as: waiter)
      }
      guard ready == .ready else { break }
    }
    return said
  }
}
