import CoworkContract
import CoworkToolKit
import CoworkTransport

struct StartHandler: TaskAdmitting {
  let context: WriteContext
  let name = "dispatch_start"
  var schema: JSON {
    StartSchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await StartAnswer.call(arguments, context: context)
    }
  }

  /// The launch is the call; what it started is watched as a task. A refusal
  /// starts nothing and is answered as a plain call answers it.
  func admit(arguments: JSON) async -> TaskAdmission {
    await context.admit(arguments, schema: schema, watching: .launch) { arguments in
      let launched = try await StartAnswer.launch(arguments, context: context)
      return try Admitted(
        answer: launched.answer,
        watched: launched.started,
        backend: arguments.string("backend"),
      )
    }
  }
}
