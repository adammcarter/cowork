import CoworkToolKit

enum OutputSchema {
  static let value = WriteSchema.make(
    name: "dispatch_output",
    properties: [
      "id": ["type": "string"],
      "source": [
        "type": "string",
        "enum": [
          "stdout",
          "stderr",
        ],
      ],
      "cursor": ["type": "string"],
      "max_bytes": ["type": "integer"],
      "view": [
        "type": "string",
        "enum": [
          "bytes",
          "text",
        ],
      ],
    ],
    required: [
      "id",
      "source",
    ],
  )
}
