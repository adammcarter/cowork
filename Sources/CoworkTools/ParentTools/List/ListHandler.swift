import CoworkToolKit

struct ListHandler: ToolHandling {
  let context: ReadContext
  var name: String {
    "dispatch_list"
  }

  var schema: JSON {
    ListSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.call(name: name, arguments: arguments)
  }
}
