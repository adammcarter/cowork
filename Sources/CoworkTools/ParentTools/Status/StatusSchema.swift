import CoworkToolKit

enum StatusSchema {
  static var value: JSON {
    ReadSchema.make(
      name: "dispatch_status",
      family: .parent,
      description: """
      Read durable dispatch status. Use detail=with_full_task to include the brief, or
      detail=with_full_question for the worker's open question whole; each is a value,
      not a key. Returns cowork/2 id, state, next-for, next,
      launch and continuation facts, and optional task.
      """,
      properties: [
        "id": ["type": "string", "description": "A dispatch identifier."],
        "detail": [
          "type": "string",
          "description": """
          status_only by default; with_full_task includes the retained brief; \
          with_full_question includes the worker's open question whole.
          """,
          "enum": ["status_only", "with_full_task", "with_full_question"],
        ],
      ],
      required: ["id"],
    )
  }
}
