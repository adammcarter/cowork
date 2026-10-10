import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum AskAnswer {
  //: @use-case:tools.child.ask_waits_for_parent_answer#code
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    let id = try context.childID()
    let question = try WriteArguments.text(arguments, "question")
    let number = try await context.questions.number(for: question, id: id, context: context)
    return try await wait(
      context.clock,
      id: id,
      number: number,
      question: question,
      context: context,
    )
  }

  //: @use-case:end tools.child.ask_waits_for_parent_answer#code

  //: @use-case:tools.child.waiting_question_heartbeats#code
  private static func wait<C: Clock>(
    _ clock: C,
    id: DispatchID,
    number: Int,
    question: String,
    context: WriteContext,
  )
    async throws -> ToolResult where C.Duration == Duration
  {
    var heartbeat = clock.now.advanced(by: .seconds(15))
    while true {
      try Task.checkCancellation()
      let result = try await context.ask { .conversationStatus(request: $0, id: id) }
      guard case let .conversationStatus(view) = result else { return WriteResult.refusal(result) }
      let journal = view.journal
      if let answer = journal.questions.first(where: { $0.number == number })?.answer {
        await context.questions.delivered(question, id: id)
        return ToolResult(
          fields: ["question-id": .integer(Int64(number))],
          payloadKey: "answer",
          payload: answer,
        )
      }
      // Nobody is listening any more. The question stays outstanding in the
      // journal — it was asked, and a person may still answer it — but holding
      // this process open for a reader that has gone would turn a hang-up into
      // a hang.
      if await context.hangUp?.readerHasGone == true {
        return ToolResult(fields: [
          "answer": .null,
          "question-id": .integer(Int64(number)),
          "waiting": false,
          "reason": "the caller hung up; the question is still outstanding",
        ])
      }
      if clock.now >= heartbeat {
        _ = try await context.conversation(
          .message("Still waiting for answer to question \(number): \(Excerpt.of(question))"),
          id: id,
        )
        heartbeat = clock.now.advanced(by: .seconds(15))
      }
      try await clock.sleep(for: .milliseconds(250))
    }
  }
  //: @use-case:end tools.child.waiting_question_heartbeats#code
}
