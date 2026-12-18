import CoworkDaemon
import CoworkRecords
import CoworkToolKit
import CoworkTransport

enum ReplyAnswer {
  static func call(_ arguments: ReadArguments, context: WriteContext) async throws -> ToolResult {
    try await deliver(arguments, context: context).answer
  }

  /// Delivers one answer or reply: the answer a plain call gives, and the
  /// dispatch it was delivered to. A refusal throws.
  static func deliver(
    _ arguments: ReadArguments,
    context: WriteContext,
  ) async throws -> (answer: ToolResult, delivered: DispatchID) {
    let id = try arguments.identifier()
    let message = try WriteArguments.text(arguments, "message")
    let isQuestion = arguments.values["answers_question"] != nil
    guard isQuestion != (arguments.values["expected_turn_id"] != nil)
    else {
      throw ToolFailure(
        message: "dispatch_reply answers exactly one thing: expected_turn_id or answers_question",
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
    if isQuestion {
      return (ToolResult(fields: [
        "id": .string(id.value),
        "answer-delivery": "written",
        "in-answer-to-question": .integer(Int64(number)),
      ]), id)
    }
    return (ToolResult(fields: [
      "id": .string(id.value),
      "reply-admission": "committed",
      "in-response-to-turn": .integer(Int64(number)),
      "turn-id": .integer(Int64(journal.turn)),
      "input-transfer": "pending",
    ]), id)
  }
}
