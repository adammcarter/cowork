import CoworkToolKit

//: @use-case:tools.child.child_finish_records_report#schema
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
      "deliverables": [
        "type": "array",
        "maxItems": 32,
        "items": [
          "type": "object",
          "properties": [
            "name": ["type": "string"],
            "detail": ["type": "string"],
          ],
          "required": ["name", "detail"],
          "additionalProperties": false,
        ],
      ],
    ],
    required: [
      "outcome",
      "summary",
      "deliverables",
    ],
  )
}

//: @use-case:end tools.child.child_finish_records_report#schema
