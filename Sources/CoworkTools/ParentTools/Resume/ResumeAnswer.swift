import CoworkRecords
import CoworkWire

enum ResumeAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let predecessor = try arguments.identifier()
    let request = try LaunchArguments.request(arguments, context: context, resume: true)
    let result = try await context.ask { .followUp(
      request: $0,
      predecessor: predecessor,
      launch: request,
    ) }
    guard case let .followedUp(id) = result else { return WriteResult.refusal(result) }
    return ToolResult(fields: [
      "id": .string(id.value),
      "predecessor": .string(predecessor.value),
      "intent-display": .string(request.intent),
    ])
  }
}
