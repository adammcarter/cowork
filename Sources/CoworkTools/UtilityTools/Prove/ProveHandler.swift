import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct ProveHandler: ToolHandling {
  let context: WriteContext
  let name = "backend_prove"
  var schema: JSON {
    ProveSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await ProveAnswer.call(arguments, context: context)
    }
  }
}
