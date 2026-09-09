import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct StartHandler: ToolHandling {
  let context: WriteContext
  let name = "dispatch_start"
  var schema: JSON {
    StartSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await StartAnswer.call(arguments, context: context)
    }
  }
}
