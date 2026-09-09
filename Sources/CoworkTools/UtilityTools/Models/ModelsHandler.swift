import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct ModelsHandler: ToolHandling {
  let context: WriteContext
  let name = "backend_models"
  var schema: JSON {
    ModelsSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await ModelsAnswer.call(arguments, context: context)
    }
  }
}
