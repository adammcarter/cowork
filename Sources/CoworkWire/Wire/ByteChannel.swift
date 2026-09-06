/// ONE CONNECTION'S RAW BYTES, and the only place a descriptor is read or
/// written.
///
/// Everything above this is a value: the framing, the serialisation and the
/// session's protocol are all provable by handing bytes to a fake, because this
/// is the one seam the kernel is behind.
///
/// `push` and `waitForRoom` are deliberately BLOCKING and deliberately not
/// `async`: waiting for room on a socket is a blocking wait, and a blocking
/// wait inside a task spends one of the cooperative pool's handful of threads
/// for as long as the far end is slow. They are reached only from inside a
/// `Serialising`, which is what keeps that wait off those threads.
public protocol ByteChannel: Sendable {
  /// Bytes as they arrive, in whatever sizes the kernel hands them over in.
  /// Finishes when the far end hangs up.
  func bytes() async -> AsyncStream<[UInt8]>
  /// Take what there is room for, and say how much that was. ZERO IS NOT AN
  /// ERROR: it means no room right now, which is a wait and a retry.
  func push(_ bytes: ArraySlice<UInt8>) throws(WireFault) -> Int
  /// Wait for room on this channel, or until waiting has gone on long enough
  /// to look again.
  func waitForRoom()
  /// Let this end go. A descriptor the transport opened is closed; one a
  /// caller handed in stays the caller's.
  func letGo() async
}
