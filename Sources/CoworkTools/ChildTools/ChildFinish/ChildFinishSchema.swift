import CoworkToolKit

enum ChildFinishSchema {
  static let value = WriteSchema.make(
    name: "finish",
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
