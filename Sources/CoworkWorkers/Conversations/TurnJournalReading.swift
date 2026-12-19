/// Reads only complete sealed journal declarations for the active turn.
public protocol TurnJournalReading: Sendable {
  func result(turn: Int) async throws -> SessionTurnResult?
}
