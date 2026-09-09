package enum WriteSchema {
  package static func make(
    name: String,
    family: ToolFamily,
    description: String,
    properties: JSON,
    required: JSON,
  ) -> JSON {
    [
      "name": .string(name),
      "icons": [family.icon.entry],
      "description": .string(ToolDescription.make(
        description,
        properties: properties,
        required: required,
      )),
      "inputSchema": [
        "type": "object",
        "properties": properties,
        "required": required,
        "additionalProperties": false,
      ],
      "outputSchema": ["dispatch_start", "dispatch_resume"].contains(name)
        ? StatusContract.schema : ["type": "object"],
      "annotations": [
        "readOnlyHint": .bool(name == "backend_list" || name == "dispatch_output"),
        "destructiveHint": .bool(name == "dispatch_cancel" || name ==
          "dispatch_finish"),
        "idempotentHint": false,
        "openWorldHint": true,
      ],
    ]
  }
}
