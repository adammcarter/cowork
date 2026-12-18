import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkToolKit

enum ListAnswer {
  static func fields(
    records: [Record],
    cursor: String?,
    refusals: [SaidFailure],
    filter: LedgerFilter,
  ) -> JSON {
    var fields: [String: JSON] =
      ["dispatches": .array(records.map { record in
        // A page row is a PREVIEW: it competes with every other row for the
        // answer ceiling, so its task is bounded far tighter than the head
        // `dispatch_status` gives when one record is read on purpose.
        var fields = StatusAnswer.fields(record, preview: true)
        if case let .unknown(names) = filter.membership(record) {
          fields["filter-unknown-fields"] = .array(names.map(JSON.string))
        }
        return .object(fields)
      })]
    if let cursor {
      fields["cursor"] = .string(cursor)
    }
    if !refusals
      .isEmpty
    {
      fields["refusals"] = .array(refusals.map(refusal))
      fields["filter-unknown-fields"] = .array(filter.unknownFieldsForDamagedRecord
        .map(JSON.string))
    }
    return .object(fields)
  }

  // @use-case:tools.rendering.no-failure-detail-reaches-the-client#list-refusal-without-detail
  /// A damaged candidate as a tagged entry: the record store's word as a code
  /// a caller can branch on, and the identifier when there is one.
  ///
  /// The underlying words are the system's: a decoder's description of a
  /// damaged record, which can quote the record's bytes and run to megabytes.
  /// They stay with the daemon; the code and the id say which record and what
  /// kind of damage, and that is all a page carries.
  static func refusal(_ failure: SaidFailure) -> JSON {
    var fields: [String: JSON] = ["code": .string(failure.word.text)]
    if let id = failure.id {
      fields["id"] = .string(id)
    }
    return .object(fields)
  }

  // @use-case:end tools.rendering.no-failure-detail-reaches-the-client#list-refusal-without-detail
}

extension ReadContext {
  func list(_ arguments: ReadArguments) async throws -> ToolResult {
    let filter = try arguments.filter(session: session)
    let size = try arguments.pageSize()
    let key = try arguments.string("cursor")
    let result = try await ask {
      .list(request: $0, filter: filter, token: key ?? "keyset:", offset: nil, limit: size)
    }
    guard case let .listed(token, records, offset, refusals) = result
    else { return WriteResult.refusal(result) }
    let next = offset == nil ? nil : token
    return ToolResult(fields: ListAnswer.fields(
      records: records,
      cursor: next,
      refusals: refusals,
      filter: filter,
    ))
  }
}
