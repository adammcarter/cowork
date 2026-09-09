import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct BackendsHandler: ToolHandling {
  let context: WriteContext
  let name = "backend_list"
  var schema: JSON {
    BackendsSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await BackendsAnswer.call(arguments, context: context)
    }
  }
}
