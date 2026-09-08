enum StatusSchema {
  static var value: JSON {
    ReadSchema.make(
      name: "dispatch_status",
      properties: [
        "id": ["type": "string", "description": "A dispatch identifier."],
        "detail": [
          "type": "string",
          "description": "status_only by default; with_full_task is currently unsupported.",
          "enum": ["status_only", "with_full_task"],
        ],
      ],
      required: ["id"],
    )
  }
}
