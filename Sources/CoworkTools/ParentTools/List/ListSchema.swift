import CoworkToolKit

enum ListSchema {
  static var value: JSON {
    ReadSchema.make(
      name: "dispatch_list",
      description: """
      List dispatches by scope and exact filters. Returns dispatches containing status facts,
      optional cursor and refusals. A cursor belongs to this session and exact query.
      """,
      properties: [
        "scope": [
          "type": "string",
          "description": "Required: session or global. Global includes predecessor work.",
          "enum": ["session", "global"],
        ],
        "cursor": [
          "type": "string",
          "description": "Continuation for this session and exact filter only.",
        ],
        "max_rows": [
          "type": "integer",
          "description": "At least 1. Omitted means no row limit; the byte ceiling still applies.",
        ],
        "id": ["type": "string", "description": "Exact dispatch id."],
        "state": ["type": "string", "description": "Exact lifecycle state."],
        "backend": ["type": "string", "description": "Exact stored backend name."],
        "task": [
          "type": "string",
          "description": "Legacy task filter; currently unsupported.",
        ],
        "workspace": [
          "type": ["string", "null"],
          "description": "Legacy workspace filter; currently unsupported.",
        ],
        "tag": ["type": "string", "description": "Exact UTF-8 tag spelling."],
      ],
      required: ["scope"],
    )
  }
}
