import CoworkToolKit

enum ChildFinishSchema {
  static let value = WriteSchema.make(
    name: "finish",
    description: """
    Record a child report; deliverables contains at most 32 objects with exactly name and
    detail strings. Returns recorded, settled=false and outcome; reporting does not settle
    the process.
    """,
    properties: [
      "outcome": [
        "type": "string",
        "enum": [
          "succeeded",
          "failed",
          "blocked",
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
