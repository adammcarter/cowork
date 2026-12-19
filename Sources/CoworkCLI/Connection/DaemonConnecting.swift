import CoworkContract
import CoworkDaemon
import CoworkTools
import CoworkTransport

/// Reaches a daemon that serves this session, starting one where none does,
/// and introduces the session to it.
public protocol DaemonConnecting: Sendable {
  func connect(_ hello: SessionHello) async throws -> any DaemonLink
}
