import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct TellHandler: ToolHandling {
  let context: WriteContext
  let name = "tell_parent"
  var schema: JSON {
    TellSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await TellAnswer.call(arguments, context: context)
    }
  }
}
