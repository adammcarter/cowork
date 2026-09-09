import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum FinishAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let id = try arguments.identifier()
    let number = try WriteArguments.counter(arguments, "expected_turn_id")
    let journal = try await context.conversation(.finish(expected: number), id: id)
    return ToolResult(fields: [
      "id": .string(id.value),
      "turn-id": .integer(Int64(journal.turn)),
      "phase": .string(journal.phase.rawValue),
    ])
  }
}
