import CoworkRecords
import CoworkToolKit

enum ListAnswer {
  static func fields(records: [Record], cursor: String?, refusals: [RecordStoreFailure]) -> JSON {
    var fields: [String: JSON] =
      ["dispatches": .array(records.map { .object(StatusAnswer.fields($0)) })]
    if let cursor {
      fields["cursor"] = .string(cursor)
    }
    if !refusals
      .isEmpty
    {
      fields["refusals"] = .array(refusals.map { .string(String(describing: $0)) })
    }
    return .object(fields)
  }
}

extension ReadContext {
  func list(_ arguments: ReadArguments) async throws -> ToolResult {
    let filter = try arguments.filter(session: session)
    let size = try arguments.pageSize()
    let key = try arguments.string("cursor")
    var cursor: ReadCursor?
    if let key {
      cursor = try await cursors.read(
        key,
        tool: "list",
        fingerprint: arguments.fingerprint,
      )
    }
    let result = try await ask {
      .list(request: $0, filter: filter, token: cursor?.token, offset: cursor?.offset, limit: size)
    }
    guard case let .listed(token, records, offset, refusals) = result
    else { return RegistryFailure.result(result) }
    var next: String?
    if let offset {
      guard offset > (cursor?.offset ?? 0), !token.isEmpty else {
        throw ToolFailure(kind: "fault", message: "Invalid daemon page progress")
      }
      next = await cursors.retain(ReadCursor(
        tool: "list",
        fingerprint: arguments.fingerprint,
        token: token,
        offset: offset,
      ))
    }
    return ToolResult(fields: ListAnswer.fields(records: records, cursor: next, refusals: refusals))
  }
}
