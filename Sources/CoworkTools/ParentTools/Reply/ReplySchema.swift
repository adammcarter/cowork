import CoworkToolKit

enum ReplySchema {
  static let value = WriteSchema.make(
    name: "dispatch_reply",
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
