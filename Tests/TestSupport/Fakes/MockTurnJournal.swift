import CoworkWorkers

/// A sealed result source that proves the driver depends on journal behaviour, not file types.
public actor MockTurnJournal: TurnJournalReading {
  private let entries: [SessionTurnResult]
  public private(set) var reads: [Int] = []

  public init(_ entries: [SessionTurnResult]) {
    self.entries = entries
  }

  public func result(turn: Int) -> SessionTurnResult? {
    reads.append(turn)
    return entries.first { $0.turn == turn }
  }
}
