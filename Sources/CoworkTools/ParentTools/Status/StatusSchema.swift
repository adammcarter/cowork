import CoworkToolKit

enum StatusSchema {
  static var value: JSON {
    ReadSchema.make(
      name: "dispatch_status",
      family: .parent,
      description: """
      Read durable dispatch status. Use detail=with_full_task to include the brief, or
      detail=with_full_question for the worker's open question whole; each is a value,
      not a key. Every listed message and question has a number; one marked
      text-truncated reads whole with detail=with_full_message and message=<number>,
      or detail=with_full_question and question=<number>. Returns cowork/2 id, state,
      next-for, next, launch and continuation facts, and optional task.
      """,
      properties: [
        "id": ["type": "string", "description": "A dispatch identifier."],
        "detail": [
          "type": "string",
          "description": """
          status_only by default; with_full_task includes the retained brief; \
          with_full_question includes the worker's open question whole, or the \
          question numbered by question; with_full_message includes the message \
          numbered by message whole.
          """,
          "enum": ["status_only", "with_full_task", "with_full_question", "with_full_message"],
        ],
        // @use-case:tools.child.a-parent-reads-anything-its-worker-said-whole#number-arguments
        "message": [
          "type": "integer",
          "description": """
          With detail with_full_message: the number of the worker's message to \
          read whole, as conversation.messages lists it. At least 1.
          """,
        ],
        "question": [
          "type": "integer",
          "description": """
          With detail with_full_question: the number of the worker's question, \
          answered or open, to read whole. At least 1; omitted means the open one.
          """,
        ],
        // @use-case:end tools.child.a-parent-reads-anything-its-worker-said-whole#number-arguments
      ],
      required: ["id"],
    )
  }
}
