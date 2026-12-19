import CoworkToolKit

// @use-case:tools.discovery.write-registry-composes-sixteen-names#start-schema
enum StartSchema {
  static let value = WriteSchema.make(
    name: "dispatch_start",
    family: .parent,
    description: """
    Launch work. Select model as backend/model; workspace is an absolute path, provisioned
    or none. Standing text requires row support. approval takes only the word bypass; a row
    declaring approval = bypass refuses every dispatch that omits it.
    Returns cowork-next/2 status including id, next-for and next; status-evidence may be
    unavailable immediately after admission.
    """,
    properties: [
      "task": ["type": "string"],
      "backend": ["type": "string"],
      "workspace": [
        "type": "string",
        "description": """
        Where the worker runs: an absolute path to a directory it may use, provisioned for \
        a fresh private directory, or none for no directory (a model endpoint takes only none).
        """,
      ],
      "intent": ["type": "string"],
      "tags": ["type": "array", "items": ["type": "string", "maxLength": 80]],
      "interactive": ["type": "boolean"],
      "effort": ["type": "string"],
      "tool_servers": [
        "type": "array",
        "items": [
          "oneOf": [
            ["type": "string"],
            [
              "type": "object",
              "properties": [
                "name": ["type": "string"],
                "env": ["type": "object", "additionalProperties": ["type": "string"]],
              ],
              "required": ["name"],
              "additionalProperties": false,
            ],
          ],
        ],
      ],
      "standing": ["type": "string"],
      "approval": ["type": "string", "enum": ["bypass"]],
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

// @use-case:end tools.discovery.write-registry-composes-sixteen-names#start-schema
