import CoworkToolKit

enum ResumeSchema {
  static let value = WriteSchema.make(
    name: "dispatch_resume",
    properties: [
      "id": ["type": "string"],
      "task": ["type": "string"],
      "intent": ["type": "string"],
      "tags": ["type": "array"],
      "model": ["type": "string"],
      "workspace": ["oneOf": [["type": "null"], ["type": "string"]]],
      "tool_servers": ["type": "array"],
      "workers": ["type": "string", "enum": ["attached", "detached"]],
      "teardown": ["type": "object"],
      "effort": ["type": "string"],
      "standing": ["type": "string"],
      "acknowledge_changed_backend": [
        "type": "object",
        "properties": [
          "predecessor": ["type": "string"],
          "predecessor_fingerprint": ["type": "string"],
          "current_fingerprint": ["type": "string"],
        ],
        "required": ["predecessor", "predecessor_fingerprint", "current_fingerprint"],
        "additionalProperties": false,
      ],
    ],
    required: [
      "id",
      "task",
      "intent",
    ],
  )
}
