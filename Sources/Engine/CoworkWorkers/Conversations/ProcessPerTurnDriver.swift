struct ProcessPerTurnDriver: SessionDriving {
  let processPerTurn = true
  let spawn: @Sendable (ConversationFrame, String) async throws -> any ProcessHandle

  func advance(
    _ frame: ConversationFrame,
    continuation: String?,
    current _: any ProcessHandle,
  ) async throws(InputFailure) -> (any ProcessHandle)? {
    guard let continuation, !continuation.isEmpty else { throw .failed }
    do { return try await spawn(frame, continuation) } catch { throw .failed }
  }

  func close(_: any ProcessHandle) async {}
}
