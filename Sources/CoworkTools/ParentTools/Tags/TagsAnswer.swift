import CoworkFailures
import CoworkRecords
import CoworkRegistry
import CoworkToolKit

enum TagsAnswer {
  static func fields(tags: [LedgerTag], cursor: String?, refusals: [SaidFailure]) -> JSON {
    var fields: [String: JSON] = ["tags": .array(tags.map {
      [
        "tag": .string($0.value),
        "tag-display": RenderedField($0.value, within: StatusAnswer.shortFieldBytes).display,
        "workers": .integer(Int64($0.workers)),
      ]
    })]
    if let cursor {
      fields["cursor"] = .string(cursor)
    }
    if !refusals
      .isEmpty
    {
      fields["refusals"] = .array(refusals.map(ListAnswer.refusal))
    }
    return .object(fields)
  }
}

extension ReadContext {
  func tags(_ arguments: ReadArguments) async throws -> ToolResult {
    let filter = try arguments.filter(session: session)
    let size = try arguments.pageSize()
    let snapshot: ReadCursor
    if let key = try arguments.string("cursor") {
      snapshot = try await cursors.read(key, tool: "tags", fingerprint: arguments.fingerprint)
    } else {
      let result = try await ask { .tags(request: $0, filter: filter) }
      guard case let .tags(tags, refusals) = result else { return WriteResult.refusal(result) }
      snapshot = ReadCursor(
        tool: "tags",
        fingerprint: arguments.fingerprint,
        token: nil,
        offset: 0,
        tags: tags,
        refusals: refusals,
      )
    }
    let end = snapshot.offset + min(size, snapshot.tags.count - snapshot.offset)
    let page = Array(snapshot.tags[snapshot.offset ..< end])
    var next: String?
    if end < snapshot.tags.count {
      next = await cursors.retain(ReadCursor(
        tool: "tags",
        fingerprint: snapshot.fingerprint,
        token: nil,
        offset: end,
        tags: snapshot.tags,
        refusals: snapshot.refusals,
      ))
    }
    return ToolResult(fields: TagsAnswer.fields(
      tags: page,
      cursor: next,
      refusals: snapshot.refusals,
    ))
  }
}
