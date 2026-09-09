/// Exchanges turns without owning settlement, output capture, or the session clock.
public protocol SessionDriving: Sendable {
  var processPerTurn: Bool { get }
  func advance(
    _ frame: ConversationFrame,
    continuation: String?,
    current: any ProcessHandle,
  ) async throws(InputFailure) -> (any ProcessHandle)?
  func close(_ current: any ProcessHandle) async
}
