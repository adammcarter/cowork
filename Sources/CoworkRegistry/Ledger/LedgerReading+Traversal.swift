import CoworkContract
import CoworkRecords

public extension LedgerReading {
  func traverse(
    _ filter: LedgerFilter = LedgerFilter(),
    cursor: String? = nil,
    limit: Int = 100,
  ) async throws -> LedgerTraversal {
    guard limit > 0 else { throw LedgerFailure.invalidLimit }
    let secret = try await cursorSecret()
    let after = try cursor.map { try LedgerContinuation.decode($0, filter: filter, secret: secret) }
    let page = try await candidates(after: after, limit: limit)
    let next = try page.next.map {
      try LedgerContinuation(version: 1, key: $0, filter: LedgerContinuation.fingerprint(filter))
        .encode(secret: secret)
    }
    let refusals = page.refusals.filter { failure in
      guard let id = filter.id else { return true }
      switch failure {
      case let .unreadable(candidate, _),
           let .unwritable(candidate, _): return candidate == nil || candidate == id
      case let .notFound(candidate): return candidate == id
      default: return true
      }
    }
    return LedgerTraversal(
      records: page.records.filter(filter.matches),
      refusals: refusals,
      cursor: next,
    )
  }
}
