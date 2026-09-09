/// ONE CONNECTION'S RAW BYTES, and the only place a descriptor is read or
/// written.
///
/// Everything above this is a value: the framing, the serialisation and the
/// session's protocol are all provable by handing bytes to a fake, because this
/// is the one seam the kernel is behind.
///
/// Nothing here blocks. `push` takes what the kernel has room for right now and
/// says how much that was; `waitForRoom` is a SUSPENSION until there is more,
/// so a connection whose far end is slow costs its task nothing while it waits.
public protocol ByteChannel: Sendable {
  /// Bytes as they arrive, in whatever sizes the kernel hands them over in.
  /// Finishes when the far end hangs up, or this end is let go.
  func bytes() async -> AsyncStream<[UInt8]>
  /// Take what there is room for, and say how much that was. ZERO IS NOT AN
  /// ERROR: it means no room right now, which is a wait and a retry.
  func push(_ bytes: ArraySlice<UInt8>) async throws(WireFault) -> Int
  /// Suspends until there is room on this channel, or until there never will
  /// be — the caller's next push says which.
  func waitForRoom() async
  /// Let this end go. A descriptor the transport opened is closed; one a
  /// caller handed in stays the caller's. Nothing of this channel is still
  /// reading the descriptor when this returns.
  func letGo() async
  /// Release the listener's pending-admission slot once the daemon admits the session.
  func admissionComplete() async
}

public extension ByteChannel {
  func admissionComplete() async {}
}
