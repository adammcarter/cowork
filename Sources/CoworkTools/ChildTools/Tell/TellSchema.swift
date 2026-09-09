import CoworkToolKit

enum TellSchema {
  static let value = WriteSchema.make(
    name: "tell_parent",
    family: .child,
    description: """
    Send a child message to its parent using the bound child identity. Returns sent (journal
    message count) and maximum.
    """,
    properties: [
      "level": [
        "type": "string",
        "enum": [
          "info",
          "warn",
          "error",
        ],
      ],
      "message": ["type": "string"],
    ],
    required: [
      "level",
      "message",
    ],
  )
}
