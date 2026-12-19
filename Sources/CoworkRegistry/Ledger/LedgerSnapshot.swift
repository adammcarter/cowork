import CoworkContract
import CoworkRecords
import Foundation

/// One captured view. Refusals have unknown membership, even under a filter.
/// Capture costs O(n) record reads and memory; pages never reread the store.
public struct LedgerSnapshot: Sendable {
  public let records: [Record]
  public let refusals: [RecordStoreFailure]

  public init(records: [Record], refusals: [RecordStoreFailure]) {
    self.records = records
    self.refusals = refusals
  }

  public var summary: LedgerSummary {
    LedgerSummary(records: records, unknown: refusals.count)
  }

  public var currentTags: [LedgerTag] {
    var counts: [Data: Int] = [:]
    for record in records where record.ending == nil {
      let distinct = Set((record.tags ?? []).map { Data($0.utf8) })
      for tag in distinct {
        counts[tag, default: 0] += 1
      }
    }
    return counts.keys.sorted { $0.lexicographicallyPrecedes($1) }.map {
      LedgerTag(value: String(decoding: $0, as: UTF8.self), workers: counts[$0, default: 0])
    }
  }

  /// The offset belongs to this snapshot, not to another read or process.
  public func page(offset: Int = 0, limit: Int = 100) throws(LedgerFailure) -> LedgerPage {
    guard limit > 0 else { throw .invalidLimit }
    guard offset >= 0, offset <= records.count else { throw .invalidOffset }
    let end = offset + min(limit, records.count - offset)
    return LedgerPage(
      records: Array(records[offset ..< end]),
      nextOffset: end < records.count ? end : nil,
    )
  }
}
