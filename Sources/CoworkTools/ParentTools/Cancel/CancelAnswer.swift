import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum CancelAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let id = try arguments.identifier()
    let result = try await context.ask { .cancelCorrelated(request: $0, id: id) }
    guard case let .status(record) = result else { return WriteResult.refusal(result) }
    return ToolResult(fields: .object(StatusAnswer.fields(record)))
  }
}
