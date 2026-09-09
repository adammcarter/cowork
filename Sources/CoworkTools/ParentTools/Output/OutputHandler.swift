import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct OutputHandler: ToolHandling {
  let context: WriteContext
  let name = "dispatch_output"
  var schema: JSON {
    OutputSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await OutputAnswer.call(arguments, context: context)
    }
  }
}
