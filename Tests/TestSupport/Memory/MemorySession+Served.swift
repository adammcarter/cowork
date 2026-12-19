import CoworkContract
import CoworkDaemon
import Foundation

public extension MemorySession {
  /// Asks something the daemon answers in line on this connection, and returns
  /// true once it has: by then every ask made before it on this connection has
  /// been served to the end. False if the waiting test is cancelled first.
  @discardableResult
  func served() async -> Bool {
    let request = "served-\(UUID().uuidString)"
    ask(.configurationStanding(request: request))
    return await answer(for: request) != nil
  }
}
