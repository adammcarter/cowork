/// The legacy held-stdin driver takes completion exclusively from its sealed journal.
struct JournalSessionDriver: SessionDriving, SessionResultReading {
  let processPerTurn = false
  let pollsResults = true
  let journal: any TurnJournalReading

  func poll(turn: Int) async throws -> SessionTurnResult? {
    try await journal.result(turn: turn)
  }

  func advance(_ frame: ConversationFrame, continuation: String?, current: any ProcessHandle)
    async throws(InputFailure) -> (any ProcessHandle)?
  {
    try await RetainedSessionDriver().advance(frame, continuation: continuation, current: current)
  }

  func close(_ current: any ProcessHandle) async {
    await RetainedSessionDriver().close(current)
  }
}
