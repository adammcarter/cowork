import CoworkToolKit

enum WaitSchema {
  static var value: JSON {
    ReadSchema.make(
      name: "dispatch_wait",
      properties: [
        "id": ["type": "string", "description": "A dispatch identifier."],
        "timeout_seconds": [
          "type": "number",
          "description": "Call duration, default 60 seconds. The worker is unaffected.",
        ],
      ],
      required: ["id"],
    )
  }
}
