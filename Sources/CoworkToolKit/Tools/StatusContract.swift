enum StatusContract {
  static var schema: JSON {
    var properties: [String: JSON] = [:]
    for name in [
      "id", "state", "backend", "backend-display", "intent-display", "next-for", "next",
      "task-info", "task-bound-by", "task",
      "continuation-handle", "continuation-handle-sent", "verdict", "verdict-source",
      "workspace-semantics", "current-fingerprint", "predecessor", "status-evidence",
    ] {
      properties[name] = ["type": "string"]
    }
    for name in ["answer-rest"] {
      properties[name] = ["type": "string"]
    }
    for name in ["answer", "task-display", "model", "effort", "workspace", "workspace-display"] {
      properties[name] = ["type": ["string", "null"]]
    }
    for name in [
      "task-characters", "task-elided-characters", "task-scalars", "task-bytes",
    ] {
      properties[name] = ["type": ["integer", "null"]]
    }
    properties["contract-version"] = ["type": "string", "const": "cowork-next/2"]
    properties["completed"] = ["type": "boolean"]
    properties["predecessor-inheritance-proven"] = ["type": "boolean"]
    // Truthfulness about the RAW value, beside the rendering of it.
    properties["task-truncated"] = ["type": "boolean"]
    properties["answer-truncated"] = ["type": "boolean"]
    properties["workspace-truncated"] = ["type": "boolean"]
    return [
      "type": "object",
      "properties": .object(properties),
      "required": ["id", "next-for", "contract-version"],
      "description": "cowork-next/2: retained task, launch facts and continuation presence.",
      "additionalProperties": true,
    ]
  }
}
