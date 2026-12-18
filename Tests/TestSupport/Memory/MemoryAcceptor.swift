import CoworkDaemon
import CoworkTransport

/// `Accepting` with no socket: the test hands connections in.
///
/// A connection handed before the daemon is listening is held rather than lost,
/// for the same reason a stop is: the daemon subscribes from inside a task it
/// has just started, and a test racing that is a test that passes on Tuesdays.
/// Once released, nothing more arrives — that IS the rule the daemon leans on
/// when it lets go of the way in at retirement.
public actor MemoryAcceptor: Accepting {
  public private(set) var releases = 0
  /// Connections handed in after the way in was let go, which must reach
  /// nobody.
  public private(set) var refusedAfterRelease = 0
  /// The connections refused since the way in was taken, as a socket would
  /// count them.
  public private(set) var connectionRefusal: SocketRefusal?

  private var waiting: [any SessionConnection] = []
  private var arriving: AsyncStream<any SessionConnection>.Continuation?
  private let journal: DaemonJournal?

  public init(journal: DaemonJournal? = nil) {
    self.journal = journal
  }

  public func arrivals() async -> AsyncStream<any SessionConnection> {
    await journal?.note("accept")
    let (stream, continuation) = AsyncStream<any SessionConnection>.makeStream()
    for connection in waiting {
      continuation.yield(connection)
    }
    waiting = []
    if releases > 0 {
      continuation.finish()
    }
    arriving = continuation
    return stream
  }

  /// A session arrives.
  public func hand(_ connection: any SessionConnection) {
    guard releases == 0 else {
      refusedAfterRelease += 1
      return
    }
    if let arriving {
      arriving.yield(connection)
    } else {
      waiting.append(connection)
    }
  }

  /// Connections were refused before they became sessions.
  public func refuseConnections(_ refusal: SocketRefusal) {
    connectionRefusal = refusal
  }

  public func release() async {
    releases += 1
    await journal?.note("release")
    arriving?.finish()
  }
}
