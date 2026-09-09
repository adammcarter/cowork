import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct FinishHandler: ToolHandling {
  let context: WriteContext
  let name = "dispatch_finish"
  var schema: JSON {
    FinishSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await FinishAnswer.call(arguments, context: context)
    }
  }
}
