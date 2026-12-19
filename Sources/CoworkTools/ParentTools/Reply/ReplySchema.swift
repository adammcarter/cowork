import CoworkToolKit

enum ReplySchema {
  static let value = WriteSchema.make(
    name: "dispatch_reply",
    family: .parent,
    description: """
    Deliver message to exactly one expected_turn_id or answers_question. Returns id; a turn
    reply adds reply-admission, in-response-to-turn, turn-id and input-transfer; a question
    answer adds answer-delivery and in-answer-to-question.
    """,
    properties: [
      "id": ["type": "string"],
      "message": ["type": "string"],
      "expected_turn_id": ["type": "integer"],
      "answers_question": ["type": "integer"],
    ],
    required: [
      "id",
      "message",
    ],
  )
}
