import CoworkToolKit

enum TagsSchema {
  static var value: JSON {
    ReadSchema.make(
      name: "dispatch_tags",
      family: .parent,
      description: """
      List tags by scope. Returns tags entries with tag, tag-display and workers counts,
      optional cursor and refusals.
      """,
      properties: [
        "scope": [
          "type": "string",
          "description": "Required: session or global.",
          "enum": ["session", "global"],
        ],
        "cursor": [
          "type": "string",
          "description": "Opaque continuation from this session and scope.",
        ],
        "max_rows": ["type": "integer", "description": "At least 1; byte ceiling still applies."],
      ],
      required: ["scope"],
    )
  }
}
