import CoworkContract
import CoworkRecords

/// Counts only readable members; unknown is the inventory's unclassified damage.
public struct LedgerSummary: Sendable {
  public let total: Int
  public let running: Int
  public let ended: Int
  public let completed: Int
  public let uncompleted: Int
  public let settlementFaults: Int
  public let unknown: Int
  public let states: [DispatchState: Int]

  init(records: [Record], unknown: Int) {
    total = records.count
    running = records.count(where: { $0.ending == nil })
    ended = total - running
    completed = records.count(where: { $0.completion != nil })
    uncompleted = total - completed
    settlementFaults = records.count(where: { $0.settlementFault != nil })
    self.unknown = unknown
    var counts = Dictionary(uniqueKeysWithValues: DispatchState.allCases.map { ($0, 0) })
    for record in records {
      counts[record.state, default: 0] += 1
    }
    states = counts
  }
}
