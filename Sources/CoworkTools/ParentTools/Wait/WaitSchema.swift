import CoworkToolKit

enum WaitSchema {
  static var value: JSON {
    ReadSchema.make(
      name: "dispatch_wait",
      family: .parent,
      description: """
      Wait for a dispatch event without cancelling the worker. timeout_seconds bounds this
      call (default 60); seconds is a result key, not an argument. Returns id and reason;
      bound_elapsed adds seconds and waits-run-out, asked_its_caller adds question with number
      and text, ended adds state.
      """,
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
