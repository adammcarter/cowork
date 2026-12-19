import CoworkToolKit

enum FinishSchema {
  static let value = WriteSchema.make(
    name: "dispatch_finish",
    family: .parent,
    description: """
    Finish an interactive dispatch at expected_turn_id. Returns id, turn-id and phase.
    """,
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
