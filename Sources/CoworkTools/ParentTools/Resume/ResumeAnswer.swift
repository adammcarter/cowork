import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum ResumeAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    try await launch(arguments, context: context).answer
  }

  /// Launches the follow-up: the answer a plain call gives, and the new
  /// dispatch, if one started.
  static func launch(
    _ arguments: ReadArguments,
    context: WriteContext,
  ) async throws -> (answer: ToolResult, followUp: DispatchID?) {
    let predecessor = try arguments.identifier()
    let request = try LaunchArguments.request(arguments, context: context, resume: true)
    let result = try await context.ask { .followUp(
      request: $0,
      predecessor: predecessor,
      launch: request,
    ) }
    guard case let .followedUp(id) = result else { return (WriteResult.refusal(result), nil) }
    var fields = StatusProjection.minted(id, intent: request.intent)
    fields["predecessor"] = .string(predecessor.value)
    return (ToolResult(fields: .object(fields)), id)
  }
}
