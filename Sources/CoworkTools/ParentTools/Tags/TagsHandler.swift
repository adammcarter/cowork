import CoworkToolKit

struct TagsHandler: ToolHandling {
  let context: ReadContext
  var name: String {
    "dispatch_tags"
  }

  var schema: JSON {
    TagsSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.call(name: name, arguments: arguments)
  }
}
