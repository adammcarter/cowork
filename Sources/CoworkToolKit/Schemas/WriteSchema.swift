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
      "annotations": annotations(
        name: name,
        // A name with no entry of its own behaves like a dispatch.
        default: ToolBehaviour(
          readOnly: false, destructive: false, idempotent: false, openWorld: true,
        ),
      ),
    ]
  }
}
