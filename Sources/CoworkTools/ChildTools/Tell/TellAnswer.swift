import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum TellAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let id = try context.childID()
    let level = try WriteArguments.choice(arguments, "level", allowed: [
      "info",
      "warn",
      "error",
    ])
    let message = try WriteArguments.text(arguments, "message", maximum: 65529)
    let journal = try await context.conversation(.message(level + ": " + message), id: id)
    return ToolResult(fields: [
      "sent": .integer(Int64(journal.messages.count)),
      "maximum": 4096,
    ])
  }
}
