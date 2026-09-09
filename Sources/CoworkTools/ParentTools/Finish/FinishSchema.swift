import CoworkToolKit

enum FinishSchema {
  static let value = WriteSchema.make(
    name: "dispatch_finish",
    properties: [
      "id": ["type": "string"],
      "expected_turn_id": ["type": "integer"],
    ],
    required: [
      "id",
      "expected_turn_id",
    ],
  )
}
