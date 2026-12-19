import CoworkToolKit

enum ListSchema {
  static var value: JSON {
    ReadSchema.make(
      name: "dispatch_list",
      family: .parent,
      description: """
      List dispatches by scope and exact filters. Returns dispatches containing status facts,
      optional cursor and refusals. A cursor transfers across connections
      for the same root and exact query.
      """,
      properties: [
        "scope": [
          "type": "string",
          "description": "Required: session or global. Global includes predecessor work.",
          "enum": ["session", "global"],
        ],
        "cursor": [
          "type": "string",
          "description": "Authenticated continuation for the same records root and filter.",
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
          "description": "Unicode canonical caseless substring of the full task.",
        ],
        "workspace": [
          "type": "string",
          "description": """
          Exact UTF-8 workspace path, or none for dispatches recorded with no workspace. \
          `provisioned` is a dispatch selection rather than a stored path, and is refused here.
          """,
        ],
        "tag": ["type": "string", "description": "Exact UTF-8 tag spelling."],
      ],
      required: ["scope"],
    )
  }
}
