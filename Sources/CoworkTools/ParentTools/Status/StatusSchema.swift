import CoworkToolKit

enum StatusSchema {
  static var value: JSON {
    ReadSchema.make(
      name: "dispatch_status",
      family: .parent,
      description: """
      Read durable dispatch status. Use detail=with_full_task to include the brief;
      with_full_task is a value, not a key. Returns cowork-next/2 id, state, next-for, next,
      launch and continuation facts, and optional task.
      """,
      properties: [
        "id": ["type": "string", "description": "A dispatch identifier."],
        "detail": [
          "type": "string",
          "description": "status_only by default; with_full_task includes the retained brief.",
          "enum": ["status_only", "with_full_task"],
        ],
      ],
      required: ["id"],
    )
  }
}
