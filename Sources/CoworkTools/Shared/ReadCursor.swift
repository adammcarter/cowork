import CoworkRecords
import CoworkRegistry

struct ReadCursor: Sendable {
  let tool: String
  let fingerprint: JSON
  let token: String?
  let offset: Int
  var tags: [LedgerTag] = []
  var refusals: [RecordStoreFailure] = []
}
