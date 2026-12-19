import CoworkContract
import CoworkRecords

public struct LedgerTraversal: Sendable {
  public let records: [Record]
  public let refusals: [RecordStoreFailure]
  public let cursor: String?
}
