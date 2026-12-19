import CoworkContract
import CoworkFailures

package struct ReadCursor: Sendable {
  package init(
    tool: String,
    fingerprint: JSON,
    token: String?,
    offset: Int,
    refusals: [SaidFailure] = [],
  ) {
    self.tool = tool
    self.fingerprint = fingerprint
    self.token = token
    self.offset = offset
    self.refusals = refusals
  }

  package let tool: String
  package let fingerprint: JSON
  package let token: String?
  package let offset: Int
  package var refusals: [SaidFailure] = []
}
