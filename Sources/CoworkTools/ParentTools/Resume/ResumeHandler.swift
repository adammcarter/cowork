import CoworkContract
import CoworkToolKit
import CoworkTransport

struct ResumeHandler: TaskAdmitting {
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

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#resume
  /// The follow-up is launched first; then it, never its predecessor, is
  /// watched as a resume. A refused resume makes no task.
  func admit(arguments: JSON) async -> TaskAdmission {
    await context.admit(arguments, schema: schema, watching: .resume) { arguments in
      let launched = try await ResumeAnswer.launch(arguments, context: context)
      return try Admitted(
        answer: launched.answer,
        watched: launched.followUp,
        predecessor: arguments.identifier(),
      )
    }
  }
  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#resume
}
