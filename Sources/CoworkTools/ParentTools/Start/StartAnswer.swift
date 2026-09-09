import CoworkRecords
import CoworkWire

enum StartAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let backend = try WriteArguments.text(arguments, "backend")
    let request = try LaunchArguments.request(arguments, context: context, resume: false)
    let row = String(backend
      .split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)[0])
    guard !row.isEmpty else { throw ToolFailure(message: "backend row must not be empty") }
    let result = try await context.ask { .startCorrelated(request: $0, launch: request, row: row) }
    guard case let .started(id) = result else { return WriteResult.refusal(result) }
    return ToolResult(fields: [
      "id": .string(id.value),
      "backend": .string(backend),
      "intent-display": .string(request.intent),
    ])
  }
}
