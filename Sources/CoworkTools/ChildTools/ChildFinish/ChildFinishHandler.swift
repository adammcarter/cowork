import CoworkRecords
import CoworkWire

struct ChildFinishHandler: ToolHandling {
  let context: WriteContext
  let name = "finish"
  var schema: JSON {
    ChildFinishSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await ChildFinishAnswer.call(arguments, context: context)
    }
  }
}
