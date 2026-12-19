import CoworkContract
import CoworkRecords

public struct LedgerPage: Sendable {
  public let records: [Record]
  public let nextOffset: Int?
}
