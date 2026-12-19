import CoworkTransport

/// `Accepting` over a real way in: every connection that arrives becomes one
/// session's wire.
///
/// The address is taken LAZILY, on the first ask for arrivals, because that is
/// the first moment the daemon has the lock — and taking it any earlier would
/// mean a cowork that lost the race had already cleared the socket the winner
/// is serving through.
public actor SocketAcceptor: Accepting {
  /// Why the way in could not be taken, for whoever started this daemon to
  /// read. There is nobody on a connection to say it to: there are no
  /// connections.
  public private(set) var refusal: SocketRefusal?

  public var connectionRefusal: SocketRefusal? {
    get async { await listening.connectionRefusal }
  }

  private let address: SocketAddress
  private let listening: any Listening
  private let writes: @Sendable () -> any Serialising
  private var taken = false
  private var letGone = false

  public init(
    at address: SocketAddress,
    over listening: any Listening,
    writes: @escaping @Sendable () -> any Serialising = { WriteTurns() },
  ) {
    self.address = address
    self.listening = listening
    self.writes = writes
  }

  public func arrivals() async -> AsyncStream<any SessionConnection> {
    /// A daemon that has already let go never reaches the address. That is the
    /// same rule as the one about losing the lock, said at the other end: the
    /// address belongs to whoever is serving, and clearing it is somebody
    /// else's session cut off.
    guard !letGone else { return AsyncStream { $0.finish() } }
    if !taken {
      taken = true
      do {
        try await listening.take(address)
      } catch {
        /// Kept rather than thrown: there is nobody on a connection to say it
        /// to, because there are no connections. Whoever started this daemon
        /// reads it.
        refusal = error
        return AsyncStream { $0.finish() }
      }
    }
    let channels = await listening.connections()
    let (stream, continuation) = AsyncStream<any SessionConnection>.makeStream()
    let writes = writes
    Task {
      for await channel in channels {
        continuation.yield(SocketSession(
          over: channel,
          through: writes(),
          clock: ContinuousClock(),
        ))
      }
      refusal = await listening.refusal
      continuation.finish()
    }
    return stream
  }

  public func release() async {
    guard !letGone else { return }
    letGone = true
    await listening.letGo()
  }
}
