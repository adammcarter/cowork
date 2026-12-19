import CoworkContract
import CoworkDaemon
import CoworkTransport
import Darwin

/// What the daemon says, read with no clock at all: every wait is a
/// suspension on `Readiness`, which the test's time limit ends by cancelling
/// it. A daemon that never answers is then a test that fails at its limit,
/// rather than one that guesses how long an answer may take.
public extension Caller {
  /// The next whole line, or nothing once the daemon hangs up or this wait is
  /// cancelled first.
  func nextLine() async -> String? {
    var frames = LineFrames()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    let room = buffer.count
    let waiter = Waiter()
    while !Task.isCancelled {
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
      guard await Readiness.shared.readable(descriptor, as: waiter) == .ready else { return nil }
    }
    return nil
  }

  /// The daemon's greeting, decoded exactly as a session reads it.
  func nextGreeting() async -> Greeting? {
    guard let said = await nextLine() else { return nil }
    return try? WireCoder().decode(Greeting.self, from: said)
  }
}
