import CoworkCLI
import CoworkContract
import CoworkDaemon
import CoworkTools
import CoworkTransport

/// Hands out the daemons it was given, one per connect, and says each
/// connect as it begins. A held connector waits for `release()` before
/// answering, so a test can act while a connect is under way.
public actor MockDaemonConnector: DaemonConnecting {
  public nonisolated let attempts: AsyncStream<SessionHello>
  private let attempted: AsyncStream<SessionHello>.Continuation
  private var daemons: [MockBinaryDaemon]
  private var isHeld: Bool
  public private(set) var connects = 0
  private var held: [CheckedContinuation<Void, Never>] = []

  public init(_ daemons: [MockBinaryDaemon], held: Bool = false) {
    (attempts, attempted) = AsyncStream.makeStream()
    self.daemons = daemons
    isHeld = held
  }

  public func connect(_ hello: SessionHello) async throws -> any DaemonLink {
    connects += 1
    attempted.yield(hello)
    if isHeld {
      await withCheckedContinuation { held.append($0) }
    }
    guard !daemons.isEmpty else {
      throw BinaryFailure(DaemonStartFailure.unavailable, status: 69)
    }
    return daemons.removeFirst()
  }

  public func release() {
    isHeld = false
    let waiting = held
    held.removeAll()
    for continuation in waiting {
      continuation.resume()
    }
  }
}
