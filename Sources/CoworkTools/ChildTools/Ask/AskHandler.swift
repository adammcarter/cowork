import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct AskHandler: ToolHandling {
  let context: WriteContext
  let name = "ask_parent"
  var schema: JSON {
    AskSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await AskAnswer.call(arguments, context: context)
    }
  }
}
