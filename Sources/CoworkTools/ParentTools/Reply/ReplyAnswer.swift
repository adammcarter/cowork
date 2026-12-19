import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum ReplyAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    try await deliver(arguments, context: context).answer
  }

  /// Delivers one answer or reply: the answer a plain call gives, the
  /// dispatch it was delivered to, and where a watch of what comes next
  /// starts. A refusal throws.
  static func deliver(
    _ arguments: ReadArguments,
    context: WriteContext,
  ) async throws -> Admitted {
    let id = try arguments.identifier()
    let message = try WriteArguments.text(arguments, "message")
    let isQuestion = arguments.values["answers_question"] != nil
    guard isQuestion != (arguments.values["expected_turn_id"] != nil)
    else {
      throw ToolFailure(
        .replyAmbiguous,
        "dispatch_reply answers exactly one thing: expected_turn_id or answers_question",
      )
    }
    let number = try WriteArguments.counter(
      arguments,
      isQuestion ? "answers_question" : "expected_turn_id",
    )
    let command: ConversationCommand = isQuestion ? .answer(number: number, text: message) : .reply(
      expected: number,
      text: message,
    )
    let journal = try await context.conversation(command, id: id)
    let start = WatchStart(passingOver: command, deliveredInto: journal)
    let answer = isQuestion ? ToolResult(fields: [
      "id": .string(id.value),
      "answer-delivery": "written",
      "in-answer-to-question": .integer(Int64(number)),
    ]) : ToolResult(fields: [
      "id": .string(id.value),
      "reply-admission": "committed",
      "in-response-to-turn": .integer(Int64(number)),
      "turn-id": .integer(Int64(journal.turn)),
      "input-transfer": "pending",
    ])
    return Admitted(answer: answer, watched: id, start: start)
  }
}
