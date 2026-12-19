package enum ReadSchema {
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
      "outputSchema": name == "dispatch_status" ? StatusContract.schema : ["type": "object"],
      "annotations": annotations(
        name: name,
        // A name with no entry of its own keeps the family's shape.
        default: ToolBehaviour(
          readOnly: true, destructive: false, idempotent: true, openWorld: false,
        ),
      ),
    ]
  }
}
