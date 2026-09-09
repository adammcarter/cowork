import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum StartAnswer {
  static func call(
    _ arguments: ReadArguments,
    context: WriteContext,
    role: RoleProvenance? = nil,
  ) async throws -> ToolResult {
    let backend = try WriteArguments.text(arguments, "backend")
    let request = try LaunchArguments.request(
      arguments,
      context: context,
      resume: false,
      role: role,
    )
    let row = String(backend
      .split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)[0])
    guard !row.isEmpty else { throw ToolFailure(message: "backend row must not be empty") }
    let result = try await context.ask { .startCorrelated(request: $0, launch: request, row: row) }
    guard case let .started(id) = result else { return WriteResult.refusal(result) }
    let fields = StatusProjection.minted(id, intent: request.intent)
    return ToolResult(fields: .object(fields))
  }
}
