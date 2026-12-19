import CoworkToolKit

// @use-case:tools.discovery.write-registry-composes-sixteen-names#resume-schema
enum ResumeSchema {
  static let value = WriteSchema.make(
    name: "dispatch_resume",
    family: .parent,
    description: """
    Launch a successor of id with task and intent; omitted launch choices inherit. standing
    is fresh text, not recovered prose. Returns cowork-next/2 status including id,
    predecessor, next-for and next. acknowledge_changed_backend requires predecessor,
    predecessor_fingerprint and current_fingerprint.
    """,
    properties: [
      "id": ["type": "string"],
      "task": ["type": "string"],
      "intent": ["type": "string"],
      "tags": StartSchema.value["inputSchema"]["properties"]["tags"],
      "model": ["type": "string"],
      "workspace": [
        "type": "string",
        "description": """
        Omit it to inherit the predecessor's; otherwise an absolute path, provisioned for \
        a fresh private directory, or none for no directory.
        """,
      ],
      "tool_servers": StartSchema.value["inputSchema"]["properties"]["tool_servers"],
      "workers": ["type": "string", "enum": ["attached", "detached"]],
      "teardown": StartSchema.value["inputSchema"]["properties"]["teardown"],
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

// @use-case:end tools.discovery.write-registry-composes-sixteen-names#resume-schema
