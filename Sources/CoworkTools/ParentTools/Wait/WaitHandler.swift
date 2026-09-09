import CoworkToolKit

struct WaitHandler: ToolHandling {
  let context: ReadContext
  var name: String {
    "dispatch_wait"
  }

  var schema: JSON {
    WaitSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.call(name: name, arguments: arguments)
  }
}
