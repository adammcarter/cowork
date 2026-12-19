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
    try await launch(arguments, context: context, role: role).answer
  }

  /// Launches one dispatch: the answer a plain call gives, and the dispatch
  /// that started, if one did.
  static func launch(
    _ arguments: ReadArguments,
    context: WriteContext,
    role: RoleProvenance? = nil,
  ) async throws -> (answer: ToolResult, started: DispatchID?) {
    let backend = try WriteArguments.text(arguments, "backend")
    let request = try LaunchArguments.request(
      arguments,
      context: context,
      resume: false,
      role: role,
    )
    let row = String(backend
      .split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)[0])
    guard !row.isEmpty else { throw ToolFailure(.backendRowEmpty, "backend row must not be empty") }
    let result = try await context.ask { .startCorrelated(request: $0, launch: request, row: row) }
    guard case let .started(id) = result else { return (WriteResult.refusal(result), nil) }
    let fields = StatusProjection.minted(id, intent: request.intent)
    return (ToolResult(fields: .object(fields)), id)
  }
}
