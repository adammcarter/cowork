/// Sends signals to a process cowork did not start this lifetime, and says
/// which group it leads. The authority an adopted worker's stop is built on;
/// a test stands a table of made-up processes behind it.
public protocol ProcessSignalling: Sendable {
  /// Delivers `signal` to `pid`, or to the group `-pid` names. True when the
  /// kernel took it.
  @discardableResult
  func send(
    _ signal: Int32,
    to pid: Int32,
  ) -> Bool

  /// The process group `pid` belongs to, or nil when it cannot be read.
  func group(of pid: Int32) -> Int32?
}
