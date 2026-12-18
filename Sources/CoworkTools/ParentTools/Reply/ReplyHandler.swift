import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

struct ReplyHandler: TaskAdmitting {
  let context: WriteContext
  let name = "dispatch_reply"
  var schema: JSON {
    ReplySchema.value
  }

  func call(arguments: JSON) async -> ToolResult {
    await context.perform(arguments, schema: schema) { arguments in
      try await ReplyAnswer.call(arguments, context: context)
    }
  }

  // @use-case:tools.sdk-session.a-reply-or-resume-runs-as-a-task#reply
  /// The reply is delivered first; then the dispatch it went to is watched
  /// as a reply from just past the question answered or the turn replied to,
  /// as the delivery left it. A refused reply is answered as a plain call
  /// answers it.
  func admit(arguments: JSON) async -> TaskAdmission {
    await context.admit(arguments, schema: schema, watching: .reply) { arguments in
      try await ReplyAnswer.deliver(arguments, context: context)
    }
  }
  // @use-case:end tools.sdk-session.a-reply-or-resume-runs-as-a-task#reply
}
