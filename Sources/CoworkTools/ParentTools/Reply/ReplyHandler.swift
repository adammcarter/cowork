import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct ReplyHandler: ToolHandling {
  let context: WriteContext
  let name = "dispatch_reply"
  var schema: JSON {
    ReplySchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await ReplyAnswer.call(arguments, context: context)
    }
  }
}
