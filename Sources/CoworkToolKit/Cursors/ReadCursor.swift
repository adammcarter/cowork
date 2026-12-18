import CoworkFailures
import CoworkRecords
import CoworkRegistry

package struct ReadCursor: Sendable {
  package init(
    tool: String,
    fingerprint: JSON,
    token: String?,
    offset: Int,
    tags: [LedgerTag] = [],
    refusals: [SaidFailure] = [],
  ) {
    self.tool = tool
    self.fingerprint = fingerprint
    self.token = token
    self.offset = offset
    self.tags = tags
    self.refusals = refusals
  }

  package let tool: String
  package let fingerprint: JSON
  package let token: String?
  package let offset: Int
  package var tags: [LedgerTag] = []
  package var refusals: [SaidFailure] = []
}
