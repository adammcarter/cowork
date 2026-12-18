import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum AskAnswer {
  // @use-case:tools.child.ask-waits-for-parent-answer#code
  static func call(
    _ arguments: ReadArguments,
    context: WriteContext,
    progress: (any ProgressReporting)? = nil,
  ) async throws -> ToolResult {
    let id = try context.childID()
    let question = try WriteArguments.text(arguments, "question")
    let number = try await context.questions.number(for: question, id: id, context: context)
    return try await wait(
      context.clock,
      id: id,
      asked: QuestionExchange(number: number, text: question),
      context: context,
      progress: progress,
    )
  }

  // @use-case:end tools.child.ask-waits-for-parent-answer#code

  // @use-case:tools.child.waiting-question-heartbeats#code
  private static func wait<C: Clock>(
    _ clock: C,
    id: DispatchID,
    asked: QuestionExchange,
    context: WriteContext,
    progress: (any ProgressReporting)?,
  )
    async throws -> ToolResult where C.Duration == Duration
  {
    let (number, question) = (asked.number, asked.text)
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
        let note = "Still waiting for answer to question \(number): \(Excerpt.of(question))"
        _ = try await context.conversation(.message(note), id: id)
        // The read above has just shown the question asked and unanswered,
        // and the caller still there: only then does the call say it is alive.
        // @use-case:tools.sdk-session.a-waiting-question-reports-progress-only-while-it-is-open#reported-after-a-confirmed-read
        if journal.questions.contains(where: { $0.number == number && $0.answer == nil }) {
          await progress?.report(note)
        }
        // @use-case:end tools.sdk-session.a-waiting-question-reports-progress-only-while-it-is-open#reported-after-a-confirmed-read
        heartbeat = clock.now.advanced(by: .seconds(15))
      }
      try await clock.sleep(for: .milliseconds(250))
    }
  }
  // @use-case:end tools.child.waiting-question-heartbeats#code
}
