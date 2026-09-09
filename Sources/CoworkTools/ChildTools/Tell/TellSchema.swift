import CoworkToolKit

enum TellSchema {
  static let value = WriteSchema.make(
    name: "tell_parent",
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
