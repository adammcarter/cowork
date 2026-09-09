import CoworkToolKit

enum StartSchema {
  static let value = WriteSchema.make(
    name: "dispatch_start",
    properties: [
      "task": ["type": "string"],
      "backend": ["type": "string"],
      "workspace": ["oneOf": [
        ["type": "null"],
        ["type": "string"],
      ]],
      "intent": ["type": "string"],
      "tags": ["type": "array", "items": ["type": "string", "maxLength": 80]],
      "interactive": ["type": "boolean"],
      "effort": ["type": "string"],
      "tool_servers": ["type": "array"],
      "standing": ["type": "string"],
      "teardown": [
        "type": "object",
        "properties": [
          "command": ["type": "array", "items": ["type": "string"]],
          "on": ["type": "array", "items": ["type": "string"]],
        ],
        "required": ["command"],
        "additionalProperties": false,
      ],
      "workers": [
        "type": "string",
        "enum": [
          "attached",
          "detached",
        ],
      ],
    ],
    required: [
      "task",
      "backend",
      "workspace",
      "intent",
    ],
  )
}
