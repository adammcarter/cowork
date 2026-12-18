import CoworkTransport

/// Another `ByteChannel`, with every wait for room counted as it begins.
///
/// A real socket says "no room" only to whoever writes into it, so a test that
/// needs the sender to be stuck before the far end starts reading waits for
/// the first of these rather than sleeping and hoping the buffer filled.
public struct MockCountedChannel: ByteChannel {
  private let inner: any ByteChannel
  private let waits = Tally()

  public init(over inner: any ByteChannel) {
    self.inner = inner
  }

  public func bytes() async -> AsyncStream<[UInt8]> {
    await inner.bytes()
  }

  public func push(_ bytes: ArraySlice<UInt8>) async throws(WireFault) -> Int {
    try await inner.push(bytes)
  }

  public func waitForRoom() async {
    waits.add("room")
    await inner.waitForRoom()
  }

  public func letGo() async {
    await inner.letGo()
  }

  public func admissionComplete() async {
    await inner.admissionComplete()
  }

  /// Waits for room begun so far.
  public var waitedForRoom: Int {
    waits.count("room")
  }

  /// Returns once `count` waits for room have begun, or once the waiting test
  /// is cancelled first; the caller checks `waitedForRoom` to tell which.
  public func waited(_ count: Int) async {
    await waits.reach("room", count)
  }
}
