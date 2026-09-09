import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct CancelHandler: ToolHandling {
  let context: WriteContext
  let name = "dispatch_cancel"
  var schema: JSON {
    CancelSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await CancelAnswer.call(arguments, context: context)
    }
  }
}
