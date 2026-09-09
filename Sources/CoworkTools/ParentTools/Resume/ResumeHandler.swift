import CoworkRecords
import CoworkWire

struct ResumeHandler: ToolHandling {
  let context: WriteContext
  let name = "dispatch_resume"
  var schema: JSON {
    ResumeSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await ResumeAnswer.call(arguments, context: context)
    }
  }
}
