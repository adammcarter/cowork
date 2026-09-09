import CoworkRecords
import CoworkRegistry
import CoworkToolKit

enum ListAnswer {
  static func fields(
    records: [Record],
    cursor: String?,
    refusals: [RecordStoreFailure],
    filter: LedgerFilter,
  ) -> JSON {
    var fields: [String: JSON] =
      ["dispatches": .array(records.map { record in
        var fields = StatusAnswer.fields(record)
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
      fields["refusals"] = .array(refusals.map { .string(String(describing: $0)) })
      fields["filter-unknown-fields"] = .array(filter.unknownFieldsForDamagedRecord
        .map(JSON.string))
    }
    return .object(fields)
  }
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
    else { return RegistryFailure.result(result) }
    let next = offset == nil ? nil : token
    return ToolResult(fields: ListAnswer.fields(
      records: records,
      cursor: next,
      refusals: refusals,
      filter: filter,
    ))
  }
}
