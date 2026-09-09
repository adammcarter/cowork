struct RetainedSessionDriver: SessionDriving {
  let processPerTurn = false

  func advance(
    _ frame: ConversationFrame,
    continuation _: String?,
    current: any ProcessHandle,
  ) async throws(InputFailure) -> (any ProcessHandle)? {
    guard let input = current as? any ConversationInput else { throw .closed }
    try await input.send(frame)
    return nil
  }

  func close(_ current: any ProcessHandle) async {
    await (current as? any ConversationInput)?.closeInput()
  }
}
