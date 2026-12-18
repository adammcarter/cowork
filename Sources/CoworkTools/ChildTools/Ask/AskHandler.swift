import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct AskHandler: ToolHandling {
  let context: WriteContext
  let name = "ask_parent"
  var schema: JSON {
    AskSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await call(arguments: arguments, reporting: nil)
  }

  func call(
    arguments: JSON,
    progress: any ProgressReporting,
  ) async -> ToolResult {
    await call(arguments: arguments, reporting: progress)
  }

  private func call(
    arguments: JSON,
    reporting progress: (any ProgressReporting)?,
  ) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await AskAnswer.call(
        arguments,
        context: context,
        progress: progress,
      )
    }
  }
}
