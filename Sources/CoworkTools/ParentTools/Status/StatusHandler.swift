import CoworkToolKit

struct StatusHandler: ToolHandling {
  let context: ReadContext
  var name: String {
    "dispatch_status"
  }

  var schema: JSON {
    StatusSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.call(name: name, arguments: arguments)
  }
}
