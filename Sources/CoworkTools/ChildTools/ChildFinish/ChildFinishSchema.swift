import CoworkToolKit

enum ChildFinishSchema {
  static let value = WriteSchema.make(
    name: "finish",
    family: .child,
    description: """
    Declare a durable child outcome for settlement. Deliverables contains at most 32 objects
    with exactly name and detail strings. Returns recorded, settled=false and outcome.
    Process completion still requires observed settlement.
    """,
    properties: [
      "outcome": [
        "type": "string",
        "enum": [
          "succeeded",
          "failed",
          "blocked",
          "needs_input",
        ],
      ],
      "summary": ["type": "string"],
      "deliverables": ["type": "array"],
    ],
    required: [
      "outcome",
      "summary",
      "deliverables",
    ],
  )
}
